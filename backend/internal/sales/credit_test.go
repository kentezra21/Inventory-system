package sales

import (
	"context"
	"errors"
	"net/http"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

func TestPaymentStatus(t *testing.T) {
	cases := []struct {
		total, credit, repaid int64
		want                  string
	}{
		{1000, 0, 0, PaymentPaid},      // paid at the till
		{1000, 1000, 0, PaymentUnpaid}, // all on credit
		{1000, 700, 0, PaymentPartial}, // 300 paid at the till
		{1000, 1000, 400, PaymentPartial},
		{1000, 1000, 1000, PaymentPaid},
	}
	for _, c := range cases {
		if got := paymentStatus(c.total, c.credit, c.repaid); got != c.want {
			t.Errorf("paymentStatus(%d, %d, %d) = %s, want %s", c.total, c.credit, c.repaid, got, c.want)
		}
	}
}

func TestCreditNeedsTheCustomer(t *testing.T) {
	in := CreateInput{ClientSaleID: uuid.New(), Items: []ItemInput{{ProductID: uuid.New(), Qty: 1}},
		Payments: []PaymentLine{{Method: "credit", AmountCents: 100}}}
	if err := in.Normalize(time.Now()); err == nil {
		t.Fatal("a credit sale without a customer was accepted")
	}
	in.CustomerName, in.CustomerPhone = "Mary", "0712 000 111"
	if err := in.Normalize(time.Now()); err != nil {
		t.Fatal(err)
	}
}

func TestCreditSaleIsPaidOffOverTime(t *testing.T) {
	s, pool := newTestStore(t)
	ctx := context.Background()
	user := cashier(t, pool)
	flour := seed(t, pool, 20000, 15000, 0, 10)
	start := time.Now().Add(-time.Second)
	phone := "07" + uuid.NewString()[:8]

	in := CreateInput{ClientSaleID: uuid.New(), Items: []ItemInput{{ProductID: flour, Qty: 1}},
		CustomerName: "Mary Credit", CustomerPhone: phone,
		Payments: []PaymentLine{{Method: "cash", AmountCents: 5000}, {Method: "credit", AmountCents: 15000}}}
	if err := in.Normalize(time.Now()); err != nil {
		t.Fatal(err)
	}
	sale, err := s.Create(ctx, user, in)
	if err != nil {
		t.Fatal(err)
	}
	if sale.CreditCents != 15000 || sale.BalanceCents != 15000 || sale.PaymentStatus != PaymentPartial {
		t.Fatalf("new credit sale: %+v", sale)
	}

	open, err := s.CreditSales(ctx, CreditQuery{Status: "open", Q: phone, Limit: 10})
	if err != nil || len(open) != 1 || open[0].ID != sale.ID {
		t.Fatalf("open credit: %+v %v", open, err)
	}

	pay := func(amount int64) (Sale, error) {
		return s.RecordCreditPayment(ctx, sale.ID, user, CreditPaymentInput{Method: "mobile", AmountCents: amount})
	}
	var e *httpx.Error
	if _, err := pay(20000); !errors.As(err, &e) || e.Code != "more_than_owed" {
		t.Fatalf("paying more than owed: %v", err)
	}
	after, err := pay(10000)
	if err != nil || after.BalanceCents != 5000 || after.PaymentStatus != PaymentPartial || len(after.CreditPayments) != 1 {
		t.Fatalf("part payment: %+v %v", after, err)
	}
	after, err = pay(5000)
	if err != nil || after.BalanceCents != 0 || after.PaymentStatus != PaymentPaid {
		t.Fatalf("paid off: %+v %v", after, err)
	}
	if after.CreditPayments[1].ReceivedBy != "Till Tester" {
		t.Fatalf("received by: %+v", after.CreditPayments)
	}
	if _, err := pay(1); !errors.As(err, &e) || e.Status != http.StatusConflict {
		t.Fatalf("paying a paid sale: %v", err)
	}
	if paid, _ := s.CreditSales(ctx, CreditQuery{Status: "paid", Q: phone, Limit: 10}); len(paid) != 1 {
		t.Fatalf("paid list: %+v", paid)
	}

	p, err := s.Period(ctx, Range{From: start, To: time.Now().Add(time.Minute), CashierID: &user}, 180)
	if err != nil {
		t.Fatal(err)
	}
	if p.Summary.TotalCents != 20000 || p.Credit.GivenCents != 15000 || p.Credit.CollectedCents < 15000 ||
		len(p.Days) == 0 || len(p.TopProducts) != 1 || len(p.ByCashier) != 1 {
		t.Fatalf("period: %+v", p)
	}
}
