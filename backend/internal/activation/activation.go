// Package activation connects a shop's server to the developer's control
// plane. The developer creates the shop in the console and gets a one-time
// sign-up code; the shop's owner types it into the app, and this server
// trades it for its own token, the key its licences are signed with, and its
// first licence. No configuration files to edit.
package activation

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"sync"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/entitlement"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
	"github.com/kentezra21/inventory-system/backend/internal/license"
)

// Link is how this shop is connected, as stored after activation.
type Link struct {
	InstallationID uuid.UUID
	ShopName       string
	Token          string
	PublicKey      string
	ActivatedAt    time.Time
}

// LoadLink reads the stored connection, or nil before activation.
func LoadLink(ctx context.Context, pool *pgxpool.Pool) (*Link, error) {
	var l Link
	err := pool.QueryRow(ctx, `SELECT installation_id, shop_name, token, public_key, activated_at FROM control_link WHERE id = 1`).
		Scan(&l.InstallationID, &l.ShopName, &l.Token, &l.PublicKey, &l.ActivatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &l, nil
}

// Reporter sends heartbeats with a token until ctx ends, calling revoked if
// the control plane says the token is no longer the shop's.
type Reporter func(ctx context.Context, token string, revoked func())

type Service struct {
	pool       *pgxpool.Pool
	lic        *entitlement.Manager
	controlURL string
	// manualToken is CONTROL_TOKEN, for shops connected by hand.
	manualToken string
	// pinned is the key built into release builds; activation replies must
	// carry the same one.
	pinned  ed25519.PublicKey
	version string
	report  Reporter
	client  *http.Client

	mu     sync.Mutex
	token  string
	cancel context.CancelFunc
	ctx    context.Context
}

func New(pool *pgxpool.Pool, lic *entitlement.Manager, controlURL, manualToken string, pinned ed25519.PublicKey,
	version string, report Reporter) *Service {
	return &Service{
		pool: pool, lic: lic, controlURL: controlURL, manualToken: manualToken, pinned: pinned, version: version,
		report: report, client: &http.Client{Timeout: 20 * time.Second},
	}
}

// Start begins reporting with the manual token or the stored one; with
// neither, the shop waits to be activated. ctx bounds every reporter.
func (s *Service) Start(ctx context.Context) error {
	s.mu.Lock()
	s.ctx = ctx
	s.mu.Unlock()
	if s.controlURL == "" {
		return nil
	}
	if s.manualToken != "" {
		s.connect(s.manualToken)
		return nil
	}
	link, err := LoadLink(ctx, s.pool)
	if err != nil {
		return err
	}
	if link == nil {
		slog.Info("waiting for activation: the owner enters the sign-up code in the app")
		s.lic.AwaitActivation()
		return nil
	}
	slog.Info("connected to the control plane", "shop", link.ShopName, "installation", link.InstallationID)
	s.connect(link.Token)
	return nil
}

// Connection is the control plane's address and this shop's current token;
// the token is empty while the shop isn't connected.
func (s *Service) Connection() (url, token string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.controlURL, s.token
}

// connect replaces any running reporter with one using token.
func (s *Service) connect(token string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.cancel != nil {
		s.cancel()
	}
	if s.ctx == nil || s.report == nil {
		s.token = token
		return
	}
	ctx, cancel := context.WithCancel(s.ctx)
	s.token, s.cancel = token, cancel
	go s.report(ctx, token, func() { s.revoked(token) })
}

// revoked handles the control plane disowning token. A token replaced by a
// newer activation on this same server is ignored.
func (s *Service) revoked(token string) {
	s.mu.Lock()
	current := s.token == token
	if current {
		s.token = ""
		if s.cancel != nil {
			s.cancel()
			s.cancel = nil
		}
	}
	s.mu.Unlock()
	if !current {
		return
	}
	slog.Warn("the control plane disconnected this server; it needs activating again")
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if _, err := s.pool.Exec(ctx, `DELETE FROM control_link WHERE id = 1`); err != nil {
		slog.Warn("forget control link", "err", err)
	}
	s.lic.Disconnected(ctx)
}

// Status is what the apps show about activation.
type Status struct {
	// unmanaged (no control plane), needs_activation, or activated.
	State       string     `json:"state"`
	ShopName    string     `json:"shop_name"`
	ActivatedAt *time.Time `json:"activated_at"`
	Manual      bool       `json:"manual"` // connected with CONTROL_TOKEN
}

func (s *Service) Status(ctx context.Context) (Status, error) {
	switch {
	case s.controlURL == "":
		return Status{State: "unmanaged"}, nil
	case s.manualToken != "":
		return Status{State: "activated", Manual: true}, nil
	}
	link, err := LoadLink(ctx, s.pool)
	if err != nil {
		return Status{}, err
	}
	if link == nil {
		return Status{State: "needs_activation"}, nil
	}
	return Status{State: "activated", ShopName: link.ShopName, ActivatedAt: &link.ActivatedAt}, nil
}

type activateReply struct {
	InstallationID uuid.UUID      `json:"installation_id"`
	Name           string         `json:"name"`
	Token          string         `json:"token"`
	PublicKey      string         `json:"public_key"`
	Entitlement    license.Signed `json:"entitlement"`
}

// Activate trades a sign-up code for this shop's connection. Activating a
// shop that is already connected moves it onto the new code (a new
// computer, or after the developer issued a new code).
func (s *Service) Activate(ctx context.Context, by uuid.UUID, code string) (Status, error) {
	if s.controlURL == "" {
		return Status{}, httpx.BadRequest("this server isn't set up for NK Flow activation (no control plane)")
	}
	if s.manualToken != "" {
		return Status{}, httpx.Conflict("this server is connected with CONTROL_TOKEN; remove it to use a sign-up code")
	}
	body, _ := json.Marshal(map[string]string{"code": code, "version": s.version})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, s.controlURL+"/control/v1/activate", bytes.NewReader(body))
	if err != nil {
		return Status{}, err
	}
	req.Header.Set("Content-Type", "application/json")
	res, err := s.client.Do(req)
	if err != nil {
		slog.Warn("activation: control plane unreachable", "err", err)
		return Status{}, &httpx.Error{Status: http.StatusServiceUnavailable, Code: "control_unreachable",
			Message: "Couldn't reach NK Flow. Check this server's internet connection and try again."}
	}
	defer res.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	if res.StatusCode != http.StatusOK {
		var e struct {
			Error *httpx.Error `json:"error"`
		}
		if json.Unmarshal(raw, &e) == nil && e.Error != nil && res.StatusCode < 500 {
			e.Error.Status = res.StatusCode
			return Status{}, e.Error
		}
		return Status{}, &httpx.Error{Status: http.StatusBadGateway, Code: "control_error",
			Message: fmt.Sprintf("NK Flow couldn't activate the shop right now (%s). Try again shortly.", res.Status)}
	}
	var r activateReply
	if err := json.Unmarshal(raw, &r); err != nil || r.Token == "" {
		return Status{}, &httpx.Error{Status: http.StatusBadGateway, Code: "control_error", Message: "NK Flow sent an unexpected reply."}
	}
	pub, err := license.ParsePublicKey(r.PublicKey)
	if err != nil {
		return Status{}, &httpx.Error{Status: http.StatusBadGateway, Code: "control_error", Message: "NK Flow sent an unexpected key."}
	}
	if s.pinned != nil && !s.pinned.Equal(pub) {
		return Status{}, &httpx.Error{Status: http.StatusBadGateway, Code: "control_mismatch",
			Message: "The activation reply didn't come from NK Flow."}
	}
	if _, err := r.Entitlement.Verify(pub); err != nil {
		return Status{}, &httpx.Error{Status: http.StatusBadGateway, Code: "control_mismatch",
			Message: "The activation reply didn't come from NK Flow."}
	}

	var activatedBy *uuid.UUID
	if by != uuid.Nil {
		activatedBy = &by
	}
	if _, err := s.pool.Exec(ctx, `
		INSERT INTO control_link (id, installation_id, shop_name, token, public_key, activated_by, activated_at)
		VALUES (1, $1, $2, $3, $4, $5, now())
		ON CONFLICT (id) DO UPDATE SET installation_id = EXCLUDED.installation_id, shop_name = EXCLUDED.shop_name,
		       token = EXCLUDED.token, public_key = EXCLUDED.public_key, activated_by = EXCLUDED.activated_by,
		       activated_at = EXCLUDED.activated_at`,
		r.InstallationID, r.Name, r.Token, r.PublicKey, activatedBy); err != nil {
		return Status{}, err
	}
	if err := s.lic.Activated(ctx, pub, r.Entitlement); err != nil {
		return Status{}, err
	}
	slog.Info("shop activated", "shop", r.Name, "installation", r.InstallationID)
	s.connect(r.Token)
	return s.Status(ctx)
}

// RedeemOwnerReset has the control plane check, and use up, an owner
// password reset code the developer issued for this shop. Its errors are
// ready to show the owner: invalid_code, code_expired, rate_limited,
// not_connected or control_unreachable. None is a 401, which the apps take
// to mean their session ended.
func (s *Service) RedeemOwnerReset(ctx context.Context, code string) error {
	url, token := s.Connection()
	if url == "" || token == "" {
		return &httpx.Error{Status: http.StatusConflict, Code: "not_connected",
			Message: "This shop isn’t connected to NK Flow, so a reset code can’t be checked. Call NK Flow for help."}
	}
	body, _ := json.Marshal(map[string]string{"code": code})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url+"/control/v1/ingest/owner-reset", bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+token)
	res, err := s.client.Do(req)
	if err != nil {
		slog.Warn("owner reset: control plane unreachable", "err", err)
		return &httpx.Error{Status: http.StatusServiceUnavailable, Code: "control_unreachable",
			Message: "Couldn’t reach NK Flow to check the code. Check the internet connection and try again."}
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusNoContent {
		return nil
	}
	raw, _ := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	var e struct {
		Error *httpx.Error `json:"error"`
	}
	switch {
	case res.StatusCode == http.StatusUnauthorized:
		return &httpx.Error{Status: http.StatusConflict, Code: "not_connected",
			Message: "This shop is no longer connected to NK Flow. Call NK Flow for help."}
	case res.StatusCode < 500 && json.Unmarshal(raw, &e) == nil && e.Error != nil:
		e.Error.Status = res.StatusCode
		return e.Error
	}
	return &httpx.Error{Status: http.StatusBadGateway, Code: "control_error",
		Message: fmt.Sprintf("NK Flow couldn’t check the code right now (%s). Try again shortly.", res.Status)}
}

// Handlers -------------------------------------------------------------------

// GetStatus is GET /activation (any signed-in user).
func (s *Service) GetStatus(w http.ResponseWriter, r *http.Request) error {
	st, err := s.Status(r.Context())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, st)
}

// PostActivate is POST /activation {"code": "K7QM-4XPT-9HDW"} (owner, admin).
func (s *Service) PostActivate(w http.ResponseWriter, r *http.Request) error {
	p, ok := auth.PrincipalFrom(r.Context())
	if !ok {
		return httpx.Unauthorized("not authenticated")
	}
	var in struct {
		Code string `json:"code"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	st, err := s.Activate(r.Context(), p.UserID, in.Code)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, st)
}
