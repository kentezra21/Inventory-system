package sales

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// Credit sales: part or all of a sale paid "on credit" (a payment with the
// method credit) is owed by the customer. Money received later is recorded
// against the sale until nothing is owed: unpaid → partial → paid.

// CreditPayment is money received later against a credit sale.
type CreditPayment struct {
	ID          uuid.UUID `json:"id"`
	Method      string    `json:"method"`
	AmountCents int64     `json:"amount_cents"`
	Reference   string    `json:"reference"`
	ReceivedBy  string    `json:"received_by"`
	CreatedAt   time.Time `json:"created_at"`
}

// CreditPaymentInput is POST /sales/{id}/credit-payments.
type CreditPaymentInput struct {
	Method      string `json:"method"`
	AmountCents int64  `json:"amount_cents"`
	Reference   string `json:"reference"`
}

func (in *CreditPaymentInput) Normalize() error {
	in.Method = strings.ToLower(strings.TrimSpace(in.Method))
	in.Reference = strings.TrimSpace(in.Reference)
	if !paymentMethods[in.Method] || in.Method == "credit" {
		return httpx.BadRequest("payment method must be cash, card, mobile or other")
	}
	if in.AmountCents <= 0 || in.AmountCents > maxPriceCents {
		return httpx.BadRequest("the amount must be greater than 0")
	}
	if len(in.Reference) > 100 {
		return httpx.BadRequest("payment reference is too long")
	}
	return nil
}

func (s *Store) creditPayments(ctx context.Context, saleID uuid.UUID) ([]CreditPayment, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT c.id, c.method, c.amount_cents, c.reference, COALESCE(u.name, ''), c.created_at
		FROM credit_payments c LEFT JOIN users u ON u.id = c.received_by
		WHERE c.sale_id = $1 ORDER BY c.created_at`, saleID)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (CreditPayment, error) {
		var c CreditPayment
		return c, row.Scan(&c.ID, &c.Method, &c.AmountCents, &c.Reference, &c.ReceivedBy, &c.CreatedAt)
	})
	if items == nil {
		items = []CreditPayment{}
	}
	return items, err
}

// RecordCreditPayment records money received against a credit sale. It
// can't be more than is still owed.
func (s *Store) RecordCreditPayment(ctx context.Context, saleID, by uuid.UUID, in CreditPaymentInput) (Sale, error) {
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var total, credit, repaid int64
		err := tx.QueryRow(ctx, `
			SELECT s.total_cents,
			       COALESCE((SELECT sum(amount_cents) FROM payments p WHERE p.sale_id = s.id AND p.method = 'credit'), 0)::bigint,
			       COALESCE((SELECT sum(amount_cents) FROM credit_payments c WHERE c.sale_id = s.id), 0)::bigint
			FROM sales s WHERE s.id = $1 AND s.status = 'completed' FOR UPDATE OF s`, saleID).Scan(&total, &credit, &repaid)
		if errors.Is(err, pgx.ErrNoRows) {
			return httpx.NotFound("sale not found")
		}
		if err != nil {
			return err
		}
		balance := credit - repaid
		switch {
		case credit == 0:
			return httpx.BadRequest("this sale wasn't on credit")
		case balance <= 0:
			return &httpx.Error{Status: http.StatusConflict, Code: "already_paid", Message: "This sale is already paid in full."}
		case in.AmountCents > balance:
			return &httpx.Error{Status: http.StatusBadRequest, Code: "more_than_owed",
				Message: fmt.Sprintf("That's more than is owed: %s.", formatCents(balance))}
		}
		_, err = tx.Exec(ctx, `
			INSERT INTO credit_payments (sale_id, method, amount_cents, reference, received_by)
			VALUES ($1, $2, $3, $4, $5)`, saleID, in.Method, in.AmountCents, in.Reference, by)
		return err
	})
	if err != nil {
		return Sale{}, err
	}
	return s.Get(ctx, saleID)
}

func formatCents(c int64) string { return fmt.Sprintf("%d.%02d", c/100, c%100) }

// CreditQuery selects credit sales.
type CreditQuery struct {
	// Status is open (still owed: unpaid or partial), unpaid, partial, paid or all.
	Status        string
	Q             string // receipt number, customer name or phone
	Limit, Offset int
}

const (
	creditSQL  = `COALESCE((SELECT sum(amount_cents) FROM payments p WHERE p.sale_id = s.id AND p.method = 'credit'), 0)`
	balanceSQL = `(` + creditSQL + ` - COALESCE((SELECT sum(amount_cents) FROM credit_payments c WHERE c.sale_id = s.id), 0))`
)

var creditStatusSQL = map[string]string{
	"open":    balanceSQL + ` > 0`,
	"unpaid":  balanceSQL + ` >= s.total_cents`,
	"partial": balanceSQL + ` > 0 AND ` + balanceSQL + ` < s.total_cents`,
	"paid":    balanceSQL + ` <= 0`,
	"all":     `true`,
}

// CreditSales lists sales made on credit, newest first.
func (s *Store) CreditSales(ctx context.Context, q CreditQuery) ([]Sale, error) {
	cond, ok := creditStatusSQL[q.Status]
	if !ok {
		return nil, httpx.BadRequest("status must be open, unpaid, partial, paid or all")
	}
	search := strings.TrimPrefix(strings.TrimSpace(q.Q), "#")
	rows, err := s.pool.Query(ctx, selectSale+`
		WHERE s.status = 'completed' AND `+creditSQL+` > 0 AND `+cond+`
		  AND ($1 = '' OR s.receipt_no::text = $1 OR s.customer_name ILIKE '%' || $1 || '%'
		       OR ($2 <> '' AND s.customer_phone LIKE '%' || $2 || '%'))
		ORDER BY s.created_at DESC, s.receipt_no DESC LIMIT $3 OFFSET $4`,
		search, NormalizePhone(search), q.Limit, q.Offset)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Sale, error) {
		x, err := scanSale(row)
		x.Items, x.Payments = []Item{}, []Payment{}
		return x, err
	})
	if items == nil {
		items = []Sale{}
	}
	return items, err
}

// CreditTotals is what customers owe now.
type CreditTotals struct {
	OutstandingCents int64 `json:"outstanding_cents"`
	OpenSales        int   `json:"open_sales"`
	Customers        int   `json:"customers"`
}

func (s *Store) CreditTotals(ctx context.Context) (CreditTotals, error) {
	var t CreditTotals
	err := s.pool.QueryRow(ctx, `
		SELECT COALESCE(sum(b), 0)::bigint, count(*), count(DISTINCT phone)
		FROM (SELECT `+balanceSQL+` AS b, s.customer_phone AS phone FROM sales s WHERE s.status = 'completed') x
		WHERE b > 0`).Scan(&t.OutstandingCents, &t.OpenSales, &t.Customers)
	return t, err
}

// Handlers -------------------------------------------------------------------

// creditAllowed: selling on credit is part of NK Flow Pro.
func (h *Handler) creditAllowed() error {
	if h.credit == nil || h.credit() {
		return nil
	}
	return &httpx.Error{Status: http.StatusForbidden, Code: "plan_feature",
		Message: "Selling on credit is part of NK Flow Pro."}
}

// Credit is GET /credit: sales on credit with what's still owed, and totals.
// ?status=open|unpaid|partial|paid|all (default open), q, limit, offset.
func (h *Handler) Credit(w http.ResponseWriter, r *http.Request) error {
	limit, err := intParam(r, "limit", 50, 1, 200)
	if err != nil {
		return err
	}
	offset, err := intParam(r, "offset", 0, 0, 1_000_000)
	if err != nil {
		return err
	}
	q := CreditQuery{Status: r.URL.Query().Get("status"), Q: r.URL.Query().Get("q"), Limit: limit, Offset: offset}
	if q.Status == "" {
		q.Status = "open"
	}
	if len(q.Q) > 80 {
		return httpx.BadRequest("q is too long")
	}
	items, err := h.store.CreditSales(r.Context(), q)
	if err != nil {
		return err
	}
	totals, err := h.store.CreditTotals(r.Context())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items, "totals": totals})
}

// RecordCreditPayment is POST /sales/{id}/credit-payments: a customer pays
// off some or all of what they owe. Returns the sale.
func (h *Handler) RecordCreditPayment(w http.ResponseWriter, r *http.Request) error {
	p, err := principal(r)
	if err != nil {
		return err
	}
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return httpx.BadRequest("invalid sale id")
	}
	var in CreditPaymentInput
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if err := in.Normalize(); err != nil {
		return err
	}
	sale, err := h.store.RecordCreditPayment(r.Context(), id, p.UserID, in)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusCreated, sale)
}
