// Package settings keeps shop-wide settings, such as what every till prints
// at the top and bottom of a receipt.
package settings

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"unicode/utf8"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// Receipt is the company information printed at the top of every receipt,
// and the receipt's footer.
type Receipt struct {
	ShopName string `json:"shop_name"` // the company's name
	Address  string `json:"address"`
	Phone    string `json:"phone"`
	Email    string `json:"email"`
	Website  string `json:"website"`
	TaxPIN   string `json:"tax_pin"`
	Footer   string `json:"footer"`
}

const receiptKey = "receipt"

// Validate trims the fields and checks they fit on a receipt.
func (r *Receipt) Validate() error {
	fields := []struct {
		name  string
		value *string
		max   int
		lines bool
	}{
		{"shop_name", &r.ShopName, 60, false},
		{"address", &r.Address, 200, true},
		{"phone", &r.Phone, 40, false},
		{"email", &r.Email, 80, false},
		{"website", &r.Website, 80, false},
		{"tax_pin", &r.TaxPIN, 20, false},
		{"footer", &r.Footer, 300, true},
	}
	for _, f := range fields {
		v := strings.ReplaceAll(strings.TrimSpace(*f.value), "\r\n", "\n")
		if !f.lines && strings.ContainsAny(v, "\n\r") {
			return httpx.BadRequest(f.name + " must be one line")
		}
		if utf8.RuneCountInString(v) > f.max {
			return httpx.BadRequest(fmt.Sprintf("%s must be at most %d characters", f.name, f.max))
		}
		*f.value = v
	}
	return nil
}

type Store struct{ pool *pgxpool.Pool }

func NewStore(pool *pgxpool.Pool) *Store { return &Store{pool: pool} }

// Receipt returns the receipt settings; empty fields until a manager sets them.
func (s *Store) Receipt(ctx context.Context) (Receipt, error) {
	var r Receipt
	var raw []byte
	err := s.pool.QueryRow(ctx, `SELECT value FROM shop_settings WHERE key = $1`, receiptKey).Scan(&raw)
	if errors.Is(err, pgx.ErrNoRows) {
		return r, nil
	}
	if err != nil {
		return r, err
	}
	return r, json.Unmarshal(raw, &r)
}

func (s *Store) SetReceipt(ctx context.Context, by uuid.UUID, r Receipt) error {
	raw, err := json.Marshal(r)
	if err != nil {
		return err
	}
	_, err = s.pool.Exec(ctx, `
		INSERT INTO shop_settings (key, value, updated_by, updated_at) VALUES ($1, $2, $3, now())
		ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_by = EXCLUDED.updated_by, updated_at = now()`,
		receiptKey, raw, by)
	return err
}

type Handler struct{ store *Store }

func NewHandler(store *Store) *Handler { return &Handler{store: store} }

// GetReceipt is GET /settings/receipt (any signed-in user: every till prints it).
func (h *Handler) GetReceipt(w http.ResponseWriter, r *http.Request) error {
	rec, err := h.store.Receipt(r.Context())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, rec)
}

// PutReceipt is PUT /settings/receipt (owner, admin, manager).
func (h *Handler) PutReceipt(w http.ResponseWriter, r *http.Request) error {
	p, ok := auth.PrincipalFrom(r.Context())
	if !ok {
		return httpx.Unauthorized("not authenticated")
	}
	var in Receipt
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if err := in.Validate(); err != nil {
		return err
	}
	if err := h.store.SetReceipt(r.Context(), p.UserID, in); err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, in)
}
