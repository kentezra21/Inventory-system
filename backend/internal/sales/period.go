package sales

import (
	"context"
	"net/http"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// Period is a weekly or monthly report: everything about the sales between
// two times, to read in the app or download.
type Period struct {
	From        time.Time    `json:"from"`
	To          time.Time    `json:"to"`
	Summary     Summary      `json:"summary"`
	Days        []DayTotal   `json:"days"` // every day in the period, zero-filled
	TopProducts []TopProduct `json:"top_products"`
	ByCashier   []GroupTotal `json:"by_cashier"`
	Credit      PeriodCredit `json:"credit"`
}

// PeriodCredit is credit given and collected in the period, and what is
// owed now.
type PeriodCredit struct {
	GivenCents       int64 `json:"given_cents"`
	CollectedCents   int64 `json:"collected_cents"`
	OutstandingCents int64 `json:"outstanding_cents"`
	OpenSales        int   `json:"open_sales"`
}

// Days returns one row per day of the shop's calendar from r.From up to (not
// including) r.To.
func (s *Store) Days(ctx context.Context, r Range, offsetMinutes int) ([]DayTotal, error) {
	rows, err := s.pool.Query(ctx, `
		WITH series AS (
			SELECT generate_series(
				(($1::timestamptz + make_interval(mins => $5)) AT TIME ZONE 'UTC')::date,
				(($2::timestamptz - interval '1 microsecond' + make_interval(mins => $5)) AT TIME ZONE 'UTC')::date,
				interval '1 day')::date AS day
		)
		SELECT to_char(d.day, 'YYYY-MM-DD'), COALESCE(sum(s.total_cents), 0)::bigint, count(s.id)
		FROM series d
		LEFT JOIN sales s ON s.status = 'completed' AND `+filter+`
		     AND ((s.created_at + make_interval(mins => $5)) AT TIME ZONE 'UTC')::date = d.day
		GROUP BY d.day ORDER BY d.day`, append(r.args(), offsetMinutes)...)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (DayTotal, error) {
		var d DayTotal
		return d, row.Scan(&d.Date, &d.TotalCents, &d.SaleCount)
	})
}

func (s *Store) Period(ctx context.Context, r Range, offsetMinutes int) (Period, error) {
	p := Period{From: r.From, To: r.To}
	var err error
	if p.Summary, err = s.Summary(ctx, r, true); err != nil {
		return p, err
	}
	if p.Days, err = s.Days(ctx, r, offsetMinutes); err != nil {
		return p, err
	}
	if p.TopProducts, err = s.TopProducts(ctx, r, 20); err != nil {
		return p, err
	}
	if p.ByCashier, err = s.Breakdown(ctx, r, ByCashier); err != nil {
		return p, err
	}
	if err = s.pool.QueryRow(ctx, `
		SELECT COALESCE((SELECT sum(p.amount_cents) FROM payments p JOIN sales s ON s.id = p.sale_id
		                 WHERE p.method = 'credit' AND s.status = 'completed' AND `+filter+`), 0)::bigint,
		       COALESCE((SELECT sum(c.amount_cents) FROM credit_payments c
		                 WHERE c.created_at >= $1 AND c.created_at < $2), 0)::bigint`,
		r.args()...).Scan(&p.Credit.GivenCents, &p.Credit.CollectedCents); err != nil {
		return p, err
	}
	totals, err := s.CreditTotals(ctx)
	p.Credit.OutstandingCents, p.Credit.OpenSales = totals.OutstandingCents, totals.OpenSales
	return p, err
}

// Period is GET /reports/period?from=&to=&utc_offset= (managers): a weekly
// or monthly report. Ranges up to about a year.
func (h *Handler) Period(w http.ResponseWriter, r *http.Request) error {
	rg, _, err := h.scope(r)
	if err != nil {
		return err
	}
	if rg.To.Sub(rg.From) > 400*24*time.Hour {
		return httpx.BadRequest("a report can cover up to a year")
	}
	offset, err := offsetParam(r)
	if err != nil {
		return err
	}
	p, err := h.store.Period(r.Context(), rg, offset)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, p)
}
