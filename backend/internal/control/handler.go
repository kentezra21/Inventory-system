package control

import (
	"context"
	"crypto/ed25519"
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/go-chi/cors"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
	"github.com/kentezra21/inventory-system/backend/internal/license"
	"github.com/kentezra21/inventory-system/backend/internal/telemetry"
)

type Handler struct {
	store    *Store
	tokens   *Tokens
	notifier Notifier
	limiter  *loginLimiter
	lic      LicenseConfig
	now      func() time.Time
	// downloads is the folder the Get NK Flow page offers files from.
	downloads string
	// pusher delivers shops' phone alerts; nil until Firebase is set up.
	pusher Pusher
	pushes pushLimiter
	// ipHeader is the header a proxy sets to the client's address; empty
	// uses the connection's. See httpx.ClientIPFrom.
	ipHeader string
	// remotes gives shops remote addresses; nil without Cloudflare set up.
	remotes *remotes
}

// WithTrustedIPHeader reads clients' addresses, for rate limits, from the
// header a proxy in front of the control plane sets (CF-Connecting-IP behind
// Cloudflare Tunnel). Only when the proxy is the only way in.
func WithTrustedIPHeader(header string) Option { return func(h *Handler) { h.ipHeader = header } }

// LicenseConfig is how the control plane signs entitlements.
type LicenseConfig struct {
	Key ed25519.PrivateKey
	// Support is shown in the apps under "Contact support to upgrade".
	Support string
	// Location is the time zone billing days are counted in.
	Location *time.Location
}

type h = httpx.HandlerFunc

// NewServer builds the control plane's HTTP API.
func NewServer(pool *pgxpool.Pool, store *Store, tokens *Tokens, notifier Notifier, lic LicenseConfig, corsOrigins []string, opts ...Option) http.Handler {
	if lic.Location == nil {
		lic.Location = time.UTC
	}
	hd := &Handler{store: store, tokens: tokens, notifier: notifier, limiter: newLoginLimiter(), lic: lic, now: time.Now}
	for _, o := range opts {
		o(hd)
	}

	r := chi.NewRouter()
	r.Use(middleware.RequestID, httpx.ClientIPFrom(hd.ipHeader), middleware.Recoverer)
	r.Use(cors.Handler(cors.Options{
		AllowedOrigins: corsOrigins,
		AllowedMethods: []string{"GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"},
		AllowedHeaders: []string{"Authorization", "Content-Type"},
		MaxAge:         300,
	}))
	r.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		if err := pool.Ping(ctx); err != nil {
			_ = httpx.JSON(w, http.StatusServiceUnavailable, map[string]string{"status": "db_unavailable"})
			return
		}
		_ = httpx.JSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})

	// The link sent to new shops: their name, the downloads and the steps.
	r.Get("/get", hd.Portal)
	r.Get("/downloads/{name}", hd.Download)

	r.Route("/control/v1", func(r chi.Router) {
		r.Method(http.MethodPost, "/auth/login", h(hd.Login))
		r.Method(http.MethodPost, "/signup/lookup", h(hd.LookupCode))
		// Shops' servers authenticate with their installation token.
		r.Method(http.MethodPost, "/ingest/heartbeat", h(hd.Heartbeat))
		r.Method(http.MethodPost, "/ingest/push", h(hd.Push))
		r.Method(http.MethodPost, "/ingest/owner-reset", h(hd.RedeemOwnerReset))
		// A new shop's server trades its sign-up code for a token.
		r.Method(http.MethodPost, "/activate", h(hd.Activate))

		r.Group(func(r chi.Router) {
			r.Use(RequireDeveloper(tokens))
			r.Method(http.MethodGet, "/me", h(hd.Me))
			r.Method(http.MethodGet, "/overview", h(hd.Overview))
			r.Method(http.MethodGet, "/installations", h(hd.List))
			r.Method(http.MethodPost, "/installations", h(hd.Create))
			r.Method(http.MethodGet, "/installations/{id}", h(hd.Get))
			r.Method(http.MethodPatch, "/installations/{id}", h(hd.Update))
			r.Method(http.MethodDelete, "/installations/{id}", h(hd.Delete))
			r.Method(http.MethodPost, "/installations/{id}/token", h(hd.Rotate))
			r.Method(http.MethodPost, "/installations/{id}/signup-code", h(hd.NewCode))
			r.Method(http.MethodPost, "/installations/{id}/owner-reset", h(hd.NewOwnerReset))
			r.Method(http.MethodPost, "/installations/{id}/dismiss-copy-warning", h(hd.DismissClone))
			r.Method(http.MethodPut, "/installations/{id}/subscription", h(hd.SetSubscription))
			r.Method(http.MethodPost, "/installations/{id}/payments", h(hd.RecordPayment))
			r.Method(http.MethodPatch, "/businesses/{id}", h(hd.RenameBusiness))
			r.Method(http.MethodGet, "/plans", h(hd.Plans))
			r.Method(http.MethodGet, "/incidents", h(hd.Incidents))
			r.Method(http.MethodGet, "/errors", h(hd.Errors))
			r.Method(http.MethodGet, "/alerts", h(hd.Alerts))
			r.Method(http.MethodPost, "/alerts/test", h(hd.TestAlert))
		})
	})
	return r
}

// Auth -----------------------------------------------------------------------

func (hd *Handler) Login(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	key := clientIP(r)
	now := hd.now()
	if err := hd.limiter.check(key, now); err != nil {
		return &httpx.Error{Status: http.StatusTooManyRequests, Code: "rate_limited",
			Message: "too many failed sign-ins; try again in 15 minutes"}
	}
	d, err := hd.store.DeveloperByEmail(r.Context(), strings.TrimSpace(in.Email))
	if err != nil && !errors.Is(err, ErrNotFound) {
		return err
	}
	if err != nil || !auth.CheckPassword(d.PasswordHash, in.Password) {
		hd.limiter.fail(key, now)
		return httpx.Unauthorized("wrong email or password")
	}
	hd.limiter.reset(key)
	tok, exp, err := hd.tokens.Issue(d.ID)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"access_token": tok, "expires_at": exp, "developer": d})
}

func clientIP(r *http.Request) string { return httpx.ClientIP(r) }

func (hd *Handler) Me(w http.ResponseWriter, r *http.Request) error {
	id, _ := developerFrom(r.Context())
	d, err := hd.store.DeveloperByID(r.Context(), id)
	if errors.Is(err, ErrNotFound) {
		return httpx.Unauthorized("account no longer exists")
	}
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, d)
}

// Ingest ---------------------------------------------------------------------

func (hd *Handler) Heartbeat(w http.ResponseWriter, r *http.Request) error {
	token := bearer(r)
	if token == "" {
		return httpx.Unauthorized("installation token required")
	}
	var hb telemetry.Heartbeat
	if err := httpx.Decode(r, &hb); err != nil {
		return err
	}
	now := hd.now()
	id, t, clone, err := hd.store.RecordHeartbeat(r.Context(), HashToken(token), hb, now)
	if errors.Is(err, ErrUnknownToken) {
		// The shop was set up again elsewhere with a new code, or deleted:
		// this server is no longer the shop's.
		return &httpx.Error{Status: http.StatusUnauthorized, Code: "unknown_installation",
			Message: "This server is no longer connected to NK Flow. Activate it with a new sign-up code."}
	}
	if err != nil {
		return err
	}
	if err := hd.store.SaveShopReport(r.Context(), id, hb.Devices, hb.License); err != nil {
		return err
	}
	sub, name, err := hd.store.Subscription(r.Context(), id)
	if err != nil {
		return err
	}
	signed, err := license.Sign(sub.Entitlement(id, name, hd.lic.Support, now), hd.lic.Key)
	if err != nil {
		return err
	}
	if clone {
		slog.Warn("installation may be running on two servers", "installation", name)
		deliver(hd.notifier, cloneAlert(name))
	}
	if t != nil {
		slog.Info("installation status", "installation", t.Name, "from", t.From, "to", t.To)
		if a, ok := alertFor(*t); ok {
			deliver(hd.notifier, a)
		}
	}
	reply := map[string]any{"ok": true, "received": len(hb.Events), "entitlement": signed}
	if hd.remotes != nil {
		if rem := hd.remotes.forHeartbeat(r.Context(), id, name, HashToken(token), hb.RemotePort); rem != nil {
			reply["remote"] = rem
		}
	}
	return httpx.JSON(w, http.StatusOK, reply)
}

// Console --------------------------------------------------------------------

func (hd *Handler) Overview(w http.ResponseWriter, r *http.Request) error {
	offset, err := intParam(r, "utc_offset", 0, -14*60, 14*60)
	if err != nil {
		return err
	}
	o, err := hd.store.Overview(r.Context(), hd.now(), offset)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, o)
}

func (hd *Handler) List(w http.ResponseWriter, r *http.Request) error {
	items, err := hd.store.Installations(r.Context(), hd.now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

type installationInput struct {
	Name    string `json:"name"`
	Contact string `json:"contact"`
	// Business groups an owner's shops: an existing business's name puts the
	// shop under it, a new name makes one, and empty means none.
	Business string `json:"business"`
}

func (in *installationInput) normalize() error {
	in.Name, in.Contact = strings.TrimSpace(in.Name), strings.TrimSpace(in.Contact)
	if in.Name == "" || len(in.Name) > 120 {
		return httpx.BadRequest("name is required (up to 120 characters)")
	}
	if len(in.Contact) > 200 {
		return httpx.BadRequest("contact is too long")
	}
	var err error
	in.Business, err = normalizeBusiness(in.Business)
	return err
}

// Create registers a shop and returns its sign-up code, once. The shop's
// server gets its token by activating with the code.
func (hd *Handler) Create(w http.ResponseWriter, r *http.Request) error {
	var in installationInput
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if err := in.normalize(); err != nil {
		return err
	}
	// A token nobody holds, until the shop activates.
	_, hash, err := NewInstallationToken()
	if err != nil {
		return err
	}
	id, err := hd.store.CreateInstallation(r.Context(), in.Name, in.Contact, hash)
	if err != nil {
		return err
	}
	if in.Business != "" {
		if err := hd.store.SetBusiness(r.Context(), id, in.Business); err != nil {
			return err
		}
	}
	code, codeHash, hint, err := NewSignupCode()
	if err != nil {
		return err
	}
	now := hd.now()
	expires, err := hd.store.NewCode(r.Context(), id, codeHash, hint, now)
	if err != nil {
		return err
	}
	inst, err := hd.store.Installation(r.Context(), id, now)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusCreated, map[string]any{"installation": inst, "signup_code": code, "expires_at": expires})
}

func (hd *Handler) Get(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	offset, err := intParam(r, "utc_offset", 0, -14*60, 14*60)
	if err != nil {
		return err
	}
	now := hd.now()
	ctx := r.Context()
	inst, err := hd.store.Installation(ctx, id, now)
	if errors.Is(err, ErrNotFound) {
		return httpx.NotFound("installation not found")
	}
	if err != nil {
		return err
	}
	if inst.RemoteURL, err = hd.store.RemoteURL(ctx, id); err != nil {
		return err
	}
	up, err := hd.store.Uptime(ctx, id, now)
	if err != nil {
		return err
	}
	daily, err := hd.store.DailyUsage(ctx, &id, 30, offset, now)
	if err != nil {
		return err
	}
	incidents, err := hd.store.Incidents(ctx, &id, 20, now)
	if err != nil {
		return err
	}
	errs, err := hd.store.ErrorGroups(ctx, ErrorFilter{InstallationID: &id, Days: 7, Limit: 20}, now)
	if err != nil {
		return err
	}
	payments, err := hd.store.Payments(ctx, id, 12)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{
		"installation": inst, "uptime": up, "daily": daily, "incidents": incidents, "errors": errs, "payments": payments,
	})
}

func (hd *Handler) Update(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	var in installationInput
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if err := in.normalize(); err != nil {
		return err
	}
	if err := hd.store.UpdateInstallation(r.Context(), id, in.Name, in.Contact); errors.Is(err, ErrNotFound) {
		return httpx.NotFound("installation not found")
	} else if err != nil {
		return err
	}
	if err := hd.store.SetBusiness(r.Context(), id, in.Business); err != nil {
		return err
	}
	inst, err := hd.store.Installation(r.Context(), id, hd.now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, inst)
}

func (hd *Handler) Delete(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	if hd.remotes != nil {
		hd.remotes.release(r.Context(), id)
	}
	if err := hd.store.DeleteInstallation(r.Context(), id); errors.Is(err, ErrNotFound) {
		return httpx.NotFound("installation not found")
	} else if err != nil {
		return err
	}
	if err := hd.store.removeEmptyBusinesses(r.Context()); err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

// Rotate issues a new token; the old one stops working at once.
func (hd *Handler) Rotate(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	token, hash, err := NewInstallationToken()
	if err != nil {
		return err
	}
	if err := hd.store.RotateToken(r.Context(), id, hash); errors.Is(err, ErrNotFound) {
		return httpx.NotFound("installation not found")
	} else if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]string{"token": token})
}

func (hd *Handler) Incidents(w http.ResponseWriter, r *http.Request) error {
	id, err := optionalID(r, "installation_id")
	if err != nil {
		return err
	}
	limit, err := intParam(r, "limit", 50, 1, 500)
	if err != nil {
		return err
	}
	items, err := hd.store.Incidents(r.Context(), id, limit, hd.now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

func (hd *Handler) Errors(w http.ResponseWriter, r *http.Request) error {
	id, err := optionalID(r, "installation_id")
	if err != nil {
		return err
	}
	days, err := intParam(r, "days", 7, 1, 120)
	if err != nil {
		return err
	}
	limit, err := intParam(r, "limit", 100, 1, 500)
	if err != nil {
		return err
	}
	q := r.URL.Query()
	f := ErrorFilter{InstallationID: id, Kind: q.Get("kind"), App: q.Get("app"), Days: days, Limit: limit}
	if f.Kind != "" && !telemetry.Kind(f.Kind).Valid() {
		return httpx.BadRequest(`kind must be "network_error", "exception" or "user_report"`)
	}
	if f.App != "" && !telemetry.App(f.App).Valid() {
		return httpx.BadRequest(`app must be "pos" or "inventory"`)
	}
	items, err := hd.store.ErrorGroups(r.Context(), f, hd.now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

func (hd *Handler) Alerts(w http.ResponseWriter, r *http.Request) error {
	d := hd.notifier.Describe()
	return httpx.JSON(w, http.StatusOK, map[string]any{"configured": d != "", "channel": d})
}

func (hd *Handler) TestAlert(w http.ResponseWriter, r *http.Request) error {
	if hd.notifier.Describe() == "" {
		return httpx.BadRequest("no notification channel is set up; set CONTROL_NTFY_URL on the control plane")
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	err := hd.notifier.Send(ctx, Alert{
		Title: "NK Flow test alert", Priority: 3, Tags: "bell",
		Body: "Alerts from your control plane reach this phone.",
	})
	if err != nil {
		return &httpx.Error{Status: http.StatusBadGateway, Code: "notify_failed", Message: "couldn't send: " + err.Error()}
	}
	return httpx.JSON(w, http.StatusOK, map[string]bool{"sent": true})
}

// Plans ------------------------------------------------------------------------

// Plans describes the features, each plan's defaults, and what a shop needs
// to verify entitlements.
func (hd *Handler) Plans(w http.ResponseWriter, r *http.Request) error {
	plans := map[license.Plan]any{}
	for _, p := range []license.Plan{license.PlanBasic, license.PlanPro} {
		f, n := license.Defaults(p)
		plans[p] = map[string]any{"features": f, "max_devices": n}
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{
		"catalog": license.Catalog, "plans": plans, "public_key": PublicKey(hd.lic.Key), "support": hd.lic.Support,
	})
}

// SetSubscription replaces a shop's plan, switches and billing. The shop
// picks it up with its next heartbeat, within a minute.
func (hd *Handler) SetSubscription(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	var sub Subscription
	if err := httpx.Decode(r, &sub); err != nil {
		return err
	}
	if err := sub.Validate(); err != nil {
		return httpx.BadRequest(err.Error())
	}
	if err := hd.store.SetSubscription(r.Context(), id, sub); errors.Is(err, ErrNotFound) {
		return httpx.NotFound("installation not found")
	} else if err != nil {
		return err
	}
	inst, err := hd.store.Installation(r.Context(), id, hd.now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, inst)
}

// RecordPayment extends the paid period and lifts a suspension.
func (hd *Handler) RecordPayment(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	var in struct {
		Months int    `json:"months"`
		Note   string `json:"note"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if in.Months < 1 || in.Months > 24 {
		return httpx.BadRequest("months must be between 1 and 24")
	}
	if len(in.Note) > 200 {
		return httpx.BadRequest("note is too long")
	}
	until, err := hd.store.RecordPayment(r.Context(), id, in.Months, strings.TrimSpace(in.Note), hd.now().In(hd.lic.Location))
	if errors.Is(err, ErrNotFound) {
		return httpx.NotFound("installation not found")
	}
	if err != nil {
		return err
	}
	inst, err := hd.store.Installation(r.Context(), id, hd.now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"paid_until": until, "installation": inst})
}

// Params -----------------------------------------------------------------------

func idParam(r *http.Request) (uuid.UUID, error) {
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return id, httpx.BadRequest("invalid id")
	}
	return id, nil
}

func optionalID(r *http.Request, name string) (*uuid.UUID, error) {
	raw := r.URL.Query().Get(name)
	if raw == "" {
		return nil, nil
	}
	id, err := uuid.Parse(raw)
	if err != nil {
		return nil, httpx.BadRequest("invalid " + name)
	}
	return &id, nil
}

func intParam(r *http.Request, name string, fallback, lo, hi int) (int, error) {
	raw := r.URL.Query().Get(name)
	if raw == "" {
		return fallback, nil
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < lo || n > hi {
		return 0, httpx.BadRequest(name + " must be between " + strconv.Itoa(lo) + " and " + strconv.Itoa(hi))
	}
	return n, nil
}
