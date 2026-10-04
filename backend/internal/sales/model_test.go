package sales

import (
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
)

func line(price int64, qty float64, taxBP int) pricedLine {
	return pricedLine{Item: Item{UnitPriceCents: price, Qty: qty, TaxRateBP: taxBP, LineTotalCents: int64(float64(price) * qty)}}
}

func TestTotalsWithoutDiscount(t *testing.T) {
	gross, total, tax := totals([]pricedLine{line(11600, 2, 1600), line(500, 1, 0)}, 0)
	if gross != 23700 || total != 23700 || tax != 3200 {
		t.Fatalf("got gross %d total %d tax %d", gross, total, tax)
	}
}

func TestTotalsSpreadDiscountAcrossLines(t *testing.T) {
	// 10% off 232.00 (16% tax) + 5.00 (no tax): the taxed line carries 23.20 of
	// the 23.70 discount, so tax falls to 208.80 × 16/116 = 28.80.
	gross, total, tax := totals([]pricedLine{line(11600, 2, 1600), line(500, 1, 0)}, 2370)
	if gross != 23700 || total != 21330 || tax != 2880 {
		t.Fatalf("got gross %d total %d tax %d", gross, total, tax)
	}
}

func TestSettle(t *testing.T) {
	pays, change, err := settle([]PaymentLine{{Method: "cash", AmountCents: 50000}}, 21330)
	if err != nil || change != 28670 || pays[0].AmountCents != 21330 {
		t.Fatalf("cash: %+v change %d err %v", pays, change, err)
	}
	pays, change, err = settle([]PaymentLine{{Method: "card", AmountCents: 10000}, {Method: "cash", AmountCents: 20000}}, 25000)
	if err != nil || change != 5000 || pays[0].AmountCents != 10000 || pays[1].AmountCents != 15000 {
		t.Fatalf("split: %+v change %d err %v", pays, change, err)
	}
	if _, _, err := settle([]PaymentLine{{Method: "card", AmountCents: 30000}}, 25000); err == nil {
		t.Fatal("card overpayment should fail")
	}
	if _, _, err := settle([]PaymentLine{{Method: "cash", AmountCents: 100}}, 25000); err == nil {
		t.Fatal("underpayment should fail")
	}
	if pays, change, err := settle(nil, 0); err != nil || change != 0 || len(pays) != 0 {
		t.Fatalf("free sale: %+v %d %v", pays, change, err)
	}
}

func TestCreateNormalize(t *testing.T) {
	now := time.Date(2026, 10, 4, 12, 0, 0, 0, time.UTC)
	p := uuid.New()
	ok := CreateInput{
		ClientSaleID: uuid.New(),
		Items:        []ItemInput{{ProductID: p, Qty: 1}, {ProductID: p, Qty: 2}},
		Payments:     []PaymentLine{{Method: " Cash ", AmountCents: 100}},
	}
	if err := ok.Normalize(now); err != nil {
		t.Fatal(err)
	}
	if len(ok.Items) != 1 || ok.Items[0].Qty != 3 || ok.Payments[0].Method != "cash" || !ok.CreatedAt.Equal(now) {
		t.Fatalf("not normalized: %+v", ok)
	}

	for name, tc := range map[string]struct {
		in   CreateInput
		want string
	}{
		"no id":    {CreateInput{Items: ok.Items}, "client_sale_id"},
		"no items": {CreateInput{ClientSaleID: uuid.New()}, "between 1 and 500"},
		"zero qty": {CreateInput{ClientSaleID: uuid.New(), Items: []ItemInput{{ProductID: p}}}, "greater than 0"},
		"bad method": {CreateInput{ClientSaleID: uuid.New(), Items: ok.Items,
			Payments: []PaymentLine{{Method: "cheque", AmountCents: 1}}}, "payment method"},
		"negative discount": {CreateInput{ClientSaleID: uuid.New(), Items: ok.Items, DiscountCents: -1}, "negative"},
	} {
		if err := tc.in.Normalize(now); err == nil || !strings.Contains(err.Error(), tc.want) {
			t.Errorf("%s: got %v, want %q", name, err, tc.want)
		}
	}

	future := now.Add(time.Hour)
	in := CreateInput{ClientSaleID: uuid.New(), Items: ok.Items, CreatedAt: &future}
	if err := in.Normalize(now); err != nil || !in.CreatedAt.Equal(now) {
		t.Fatalf("a future created_at should clamp to now: %v %v", in.CreatedAt, err)
	}
}

func TestSettleOffline(t *testing.T) {
	for _, tc := range []struct {
		name   string
		pay    []PaymentLine
		change int64
		paid   int64
		review bool
	}{
		{"exact card", []PaymentLine{{Method: "card", AmountCents: 1000}}, 0, 1000, false},
		{"cash with change", []PaymentLine{{Method: "cash", AmountCents: 1500}}, 500, 1000, false},
		{"short", []PaymentLine{{Method: "card", AmountCents: 800}}, 0, 800, true},
		{"card overpaid", []PaymentLine{{Method: "card", AmountCents: 1200}}, 0, 1200, true},
		{"split, cash change", []PaymentLine{{Method: "card", AmountCents: 600}, {Method: "cash", AmountCents: 500}}, 100, 1000, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			out, change, review := settleOffline(tc.pay, 1000)
			var paid int64
			for _, p := range out {
				paid += p.AmountCents
			}
			if change != tc.change || paid != tc.paid || review != tc.review {
				t.Fatalf("got change %d, paid %d, review %v", change, paid, review)
			}
		})
	}
}
