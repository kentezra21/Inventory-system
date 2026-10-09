package control

import (
	"context"
	"errors"
	"net/http"
	"strings"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// An owner with several shops has them under one business. Each shop keeps
// its own server, plan and billing; the business only groups them.

// BusinessRef names the business a shop belongs to.
type BusinessRef struct {
	ID   uuid.UUID `json:"id"`
	Name string    `json:"name"`
}

const deleteEmptyBusinesses = `DELETE FROM businesses b
	WHERE NOT EXISTS (SELECT 1 FROM installations i WHERE i.business_id = b.id)`

var ErrBusinessTaken = errors.New("a business with that name exists")

// SetBusiness puts a shop under the business called name, making the
// business if there's none by that name yet (names match ignoring case). An
// empty name takes the shop out of its business. Businesses left without
// shops are removed.
func (s *Store) SetBusiness(ctx context.Context, id uuid.UUID, name string) error {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit
	var business *uuid.UUID
	if name != "" {
		var b uuid.UUID
		if err := tx.QueryRow(ctx, `
			INSERT INTO businesses (name) VALUES ($1)
			ON CONFLICT ((lower(name))) DO UPDATE SET name = businesses.name RETURNING id`, name).Scan(&b); err != nil {
			return err
		}
		business = &b
	}
	if err := affected(tx.Exec(ctx, `UPDATE installations SET business_id = $2 WHERE id = $1`, id, business)); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, deleteEmptyBusinesses); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// RenameBusiness renames a business, for all its shops at once.
func (s *Store) RenameBusiness(ctx context.Context, id uuid.UUID, name string) error {
	err := affected(s.pool.Exec(ctx, `UPDATE businesses SET name = $2 WHERE id = $1`, id, name))
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23505" {
		return ErrBusinessTaken
	}
	return err
}

func (s *Store) removeEmptyBusinesses(ctx context.Context) error {
	_, err := s.pool.Exec(ctx, deleteEmptyBusinesses)
	return err
}

func normalizeBusiness(name string) (string, error) {
	name = strings.TrimSpace(name)
	if len(name) > 120 {
		return "", httpx.BadRequest("business name is too long (up to 120 characters)")
	}
	return name, nil
}

// RenameBusiness is PATCH /businesses/{id}: {"name": "..."}.
func (hd *Handler) RenameBusiness(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	var in struct {
		Name string `json:"name"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	name, err := normalizeBusiness(in.Name)
	if err != nil {
		return err
	}
	if name == "" {
		return httpx.BadRequest("name is required")
	}
	switch err := hd.store.RenameBusiness(r.Context(), id, name); {
	case errors.Is(err, ErrNotFound):
		return httpx.NotFound("business not found")
	case errors.Is(err, ErrBusinessTaken):
		return httpx.Conflict("Another business already has that name.")
	case err != nil:
		return err
	}
	return httpx.JSON(w, http.StatusOK, BusinessRef{ID: id, Name: name})
}
