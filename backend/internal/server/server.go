// Package server wires handlers, middleware and routes into one http.Handler.
package server

import (
	"context"
	"crypto/ed25519"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/go-chi/cors"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/api"
	"github.com/kentezra21/inventory-system/backend/internal/activation"
	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/config"
	"github.com/kentezra21/inventory-system/backend/internal/entitlement"
	"github.com/kentezra21/inventory-system/backend/internal/events"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
	"github.com/kentezra21/inventory-system/backend/internal/insights"
	"github.com/kentezra21/inventory-system/backend/internal/inventory"
	"github.com/kentezra21/inventory-system/backend/internal/license"
	"github.com/kentezra21/inventory-system/backend/internal/offline"
	"github.com/kentezra21/inventory-system/backend/internal/products"
	"github.com/kentezra21/inventory-system/backend/internal/push"
	"github.com/kentezra21/inventory-system/backend/internal/remote"
	"github.com/kentezra21/inventory-system/backend/internal/sales"
	"github.com/kentezra21/inventory-system/backend/internal/settings"
	"github.com/kentezra21/inventory-system/backend/internal/shifts"
	"github.com/kentezra21/inventory-system/backend/internal/telemetry"
	"github.com/kentezra21/inventory-system/backend/internal/webapps"
)

type h = httpx.HandlerFunc

// New builds the API. It relays live events between replicas until ctx is
// cancelled. lic is the shop's entitlement (see package entitlement).
func New(ctx context.Context, cfg config.Config, pool *pgxpool.Pool, lic *entitlement.Manager) http.Handler {
	hub := events.NewHub()
	bus := events.NewBus(pool, hub)
	go bus.Listen(ctx)

	tokens := auth.NewTokenService(cfg.JWTSecret, cfg.AccessTokenTTL)
	authStore := auth.NewStore(pool)
	authH := auth.NewHandler(authStore, tokens, cfg.RefreshTokenTTL)
	authH.ScanLimit = func() int { return lic.State().MaxCaptureDevices }
	productStore := products.NewStore(pool)
	salesStore := sales.NewStore(pool).WithEvents(bus)
	productH := products.NewHandler(productStore)
	inventoryStore := inventory.NewStore(pool).WithEvents(bus)
	inventoryH := inventory.NewHandler(inventoryStore).
		WithExpiryCheck(func() bool { return lic.Has(license.FeatureExpiryTracking) })
	salesH := sales.NewHandler(salesStore).
		WithArchiveCheck(func() bool { return lic.Has(license.FeatureReceiptArchive) }).
		WithCreditCheck(func() bool { return lic.Has(license.FeatureCreditSales) })
	shiftsH := shifts.NewHandler(shifts.NewStore(pool))
	insightsH := insights.NewHandler(insights.NewStore(pool))
	pro := func(f license.Feature) func(http.Handler) http.Handler { return entitlement.RequireFeature(lic, f) }
	settingsH := settings.NewHandler(settings.NewStore(pool))
	syncH := offline.NewHandler(productStore, salesStore, bus)
	eventsH := events.NewHandler(hub)
	telemetryStore := telemetry.NewStore(pool)
	telemetryH := telemetry.NewHandler(telemetryStore)
	licenseH := entitlement.NewHandler(lic)
	unlocked := entitlement.RequireUnlocked(lic)
	// Heartbeats start with the shop's token: CONTROL_TOKEN, the one stored at
	// activation, or the one the owner's sign-up code brings later.
	var pinned ed25519.PublicKey
	if cfg.ControlPublicKey != "" {
		pinned, _ = license.ParsePublicKey(cfg.ControlPublicKey) // checked at startup
	}
	// A shop's own PC with cloudflared installed gets a remote address from
	// the control plane; a shop hosted on the developer's server
	// (PUBLIC_URL) already has one.
	var tunnel *remote.Tunnel
	remotePort := 0
	if path := remote.Find(); path != "" && cfg.PublicURL == "" && cfg.ControlURL != "" {
		tunnel = remote.New(path)
		remotePort, _ = strconv.Atoi(port(cfg.Addr))
		go func() {
			<-ctx.Done()
			tunnel.Stop()
		}()
	}
	activationS := activation.New(pool, lic, cfg.ControlURL, cfg.ControlToken, pinned, cfg.Version,
		func(ctx context.Context, token string, revoked func()) {
			rep := telemetry.NewReporter(cfg.ControlURL, token, cfg.Version, pool, telemetryStore, lic)
			rep.OnRevoked = revoked
			if tunnel != nil {
				rep.RemotePort, rep.OnRemote = remotePort, tunnel.Set
				rep.OnRevoked = func() {
					tunnel.Stop() // the shop moved to another PC
					revoked()
				}
			}
			rep.Run(ctx)
		})
	if cfg.ControlURL != "" {
		authH.RedeemOwnerReset = activationS.RedeemOwnerReset
	}
	if err := activationS.Start(ctx); err != nil {
		slog.Error("control plane connection", "err", err)
	}
	// Low-stock alerts to the owner's and managers' phones, through the control plane.
	pushStore := push.NewStore(pool)
	pushH := push.NewHandler(pushStore)
	relay := push.NewRelay(pushStore, lic, activationS.Connection)
	relay.Location = cfg.Location
	go relay.Run(ctx, hub)

	r := chi.NewRouter()
	r.Use(middleware.RequestID, httpx.ClientIPFrom(cfg.TrustedIPHeader), requestLogger, middleware.Recoverer)
	r.Use(cors.Handler(cors.Options{
		AllowedOrigins: cfg.CORSOrigins,
		AllowedMethods: []string{"GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"},
		AllowedHeaders: []string{"Authorization", "Content-Type", entitlement.DeviceHeader},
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
	if !cfg.IsProduction() {
		r.Get("/openapi.yaml", api.ServeSpec)
		r.Get("/docs", api.ServeDocs)
	}

	// The installed shop server hands out the POS and Inventory web apps.
	if cfg.WebDir != "" {
		webapps.Mount(r, cfg.WebDir)
	}

	r.Route("/api/v1", func(r chi.Router) {
		// Where phones on the shop's network can reach this server.
		remoteURL := func() string {
			if tunnel == nil {
				return ""
			}
			return tunnel.URL()
		}
		r.Method(http.MethodGet, "/connect", webapps.Connect(port(cfg.Addr), cfg.PublicURL, remoteURL))
		r.Method(http.MethodPost, "/auth/login", h(authH.Login))
		r.Method(http.MethodPost, "/auth/refresh", h(authH.Refresh))
		r.Method(http.MethodPost, "/auth/join", h(authH.Join))
		// An owner who forgot their password, with a reset code from NK Flow.
		r.Method(http.MethodPost, "/auth/owner-reset", h(authH.OwnerReset))

		// The live dashboard feed. Browsers authenticate with a stream token
		// in the URL, since EventSource can't send headers.
		r.Group(func(r chi.Router) {
			r.Use(auth.AuthenticateStream(tokens))
			r.Use(auth.RequireRole(auth.RoleOwner, auth.RoleAdmin, auth.RoleManager), unlocked)
			r.Method(http.MethodGet, "/events/stream", h(eventsH.Stream))
		})

		r.Group(func(r chi.Router) {
			r.Use(auth.Authenticate(tokens))
			r.Method(http.MethodGet, "/me", h(authH.Me))
			r.Method(http.MethodPost, "/auth/password", h(authH.ChangePassword))
			// Usage pings and error reports from the apps.
			r.Method(http.MethodPost, "/telemetry", h(telemetryH.Report))
			// The shop's plan and billing, and whether this device may scan.
			r.Method(http.MethodGet, "/license", h(licenseH.License))
			// Whether this shop is activated; the owner activates it with the
			// sign-up code from NK Flow.
			r.Method(http.MethodGet, "/activation", h(activationS.GetStatus))
			r.With(auth.RequireRole(auth.RoleOwner, auth.RoleAdmin)).
				Method(http.MethodPost, "/activation", h(activationS.PostActivate))

			// Every signed-in role can read the catalog and resolve barcodes.
			r.Method(http.MethodGet, "/products", h(productH.List))
			r.Method(http.MethodGet, "/products/by-barcode/{code}", h(productH.ByBarcode))
			r.Method(http.MethodGet, "/products/{id}", h(productH.Get))

			// Stock is readable by everyone (cashiers can check what's on the shelf).
			r.Method(http.MethodGet, "/locations", h(inventoryH.Locations))
			r.Method(http.MethodGet, "/inventory/levels", h(inventoryH.Levels))
			r.Method(http.MethodGet, "/inventory/movements", h(inventoryH.Movements))
			r.Method(http.MethodGet, "/inventory/capture-mode", h(inventoryH.GetCaptureMode))
			// Every till prints the shop's receipt header and footer.
			r.Method(http.MethodGet, "/settings/receipt", h(settingsH.GetReceipt))

			// Worker hours: everyone clocks themselves in and out.
			r.With(pro(license.FeatureStaffHours)).Method(http.MethodGet, "/shifts/me", h(shiftsH.Me))
			r.With(pro(license.FeatureStaffHours)).Method(http.MethodPost, "/shifts/clock-in", h(shiftsH.ClockIn))
			r.With(pro(license.FeatureStaffHours)).Method(http.MethodPost, "/shifts/clock-out", h(shiftsH.ClockOut))

			r.Group(func(r chi.Router) {
				r.Use(auth.RequireRole(auth.RoleOwner, auth.RoleAdmin, auth.RoleManager, auth.RoleStockClerk))
				r.Method(http.MethodPost, "/products", h(productH.Create))
				r.Method(http.MethodPatch, "/products/{id}", h(productH.Update))
				r.Method(http.MethodPost, "/products/{id}/barcodes", h(productH.AddBarcode))
				r.Method(http.MethodDelete, "/products/{id}/barcodes/{code}", h(productH.RemoveBarcode))
				// Stock entry: only while a manager has capture mode on, and only
				// from devices the plan allows to scan.
			})

			// Stock entry: employees too, when a manager has given them Inventory
			// access, and only while stock capture is on.
			r.With(auth.RequireStockAccess(authStore), inventory.RequireCaptureMode(inventoryStore),
				entitlement.RequireCaptureDevice(lic)).
				Method(http.MethodPost, "/inventory/movements", h(inventoryH.Record))

			// Selling roles. Cashiers only ever see their own sales.
			r.Group(func(r chi.Router) {
				r.Use(auth.RequireRole(auth.RoleOwner, auth.RoleAdmin, auth.RoleManager, auth.RoleCashier))
				// New sales stop when the subscription locks; offline sales made
				// before still upload through /sync/sales.
				r.With(unlocked).Method(http.MethodPost, "/sales", h(salesH.Create))
				r.Method(http.MethodGet, "/sales", h(salesH.List))
				r.Method(http.MethodGet, "/sales/summary", h(salesH.Summary))
				r.Method(http.MethodGet, "/sales/{id}", h(salesH.Get))
				r.Method(http.MethodPost, "/sales/{id}/copies", h(salesH.RecordCopy))
				// Credit sales: customers pay off what they owe at the till.
				r.With(pro(license.FeatureCreditSales)).Method(http.MethodGet, "/credit", h(salesH.Credit))
				r.With(pro(license.FeatureCreditSales), unlocked).
					Method(http.MethodPost, "/sales/{id}/credit-payments", h(salesH.RecordCreditPayment))

				// Offline POS sync.
				r.Method(http.MethodGet, "/sync/catalog", h(syncH.Catalog))
				r.Method(http.MethodGet, "/sync/stock", h(syncH.Stock))
				r.Method(http.MethodPost, "/sync/sales", h(syncH.Sales))
			})

			r.Group(func(r chi.Router) {
				r.Use(auth.RequireRole(auth.RoleOwner, auth.RoleAdmin, auth.RoleManager))
				r.Method(http.MethodGet, "/devices", h(licenseH.Devices))
				// Phones that get low-stock alerts.
				r.Method(http.MethodPost, "/push/devices", h(pushH.Register))
				r.Method(http.MethodDelete, "/push/devices", h(pushH.Unregister))
				r.Method(http.MethodPost, "/devices", h(licenseH.Claim))
				r.Method(http.MethodDelete, "/devices/{id}", h(licenseH.Release))
				// Only managers turn stock capture on and off.
				r.Method(http.MethodPut, "/inventory/capture-mode", h(inventoryH.SetCaptureMode))
				r.With(pro(license.FeatureCompanyInfo)).Method(http.MethodPut, "/settings/receipt", h(settingsH.PutReceipt))
				r.With(pro(license.FeatureStaffHours)).Method(http.MethodGet, "/shifts", h(shiftsH.Report))
				r.With(pro(license.FeatureStaffHours)).Method(http.MethodPost, "/shifts/{id}/end", h(shiftsH.End))
				r.Method(http.MethodGet, "/staff", h(authH.Staff))
				r.Method(http.MethodPatch, "/staff/{id}", h(authH.UpdateStaff))
				r.Method(http.MethodPost, "/staff/{id}/password", h(authH.ResetStaffPassword))
				r.Method(http.MethodPost, "/staff/invites", h(authH.CreateInvite))
				r.Method(http.MethodDelete, "/staff/invites/{id}", h(authH.DeleteInvite))
			})

			// The manager dashboard: locked when the subscription lapses.
			r.Group(func(r chi.Router) {
				r.Use(auth.RequireRole(auth.RoleOwner, auth.RoleAdmin, auth.RoleManager), unlocked)
				r.Method(http.MethodGet, "/reports/daily", h(salesH.Daily))
				r.Method(http.MethodGet, "/reports/hourly", h(salesH.Hourly))
				r.Method(http.MethodGet, "/reports/by-cashier", h(salesH.ByCashier))
				r.Method(http.MethodGet, "/reports/by-location", h(salesH.ByLocation))
				r.Method(http.MethodGet, "/reports/top-products", h(salesH.TopProducts))
				r.Method(http.MethodGet, "/reports/stock-value", h(salesH.StockValue))
				r.Method(http.MethodGet, "/reports/forecast", h(salesH.Forecast))
				r.Method(http.MethodPost, "/events/token", h(authH.StreamToken))

				// Pro reports.
				r.With(pro(license.FeatureStaffPerformance)).Method(http.MethodGet, "/reports/staff", h(insightsH.Staff))
				r.With(pro(license.FeatureStaffPerformance)).Method(http.MethodGet, "/reports/customers", h(insightsH.Customers))
				r.With(pro(license.FeatureProductInsights)).Method(http.MethodGet, "/reports/products", h(insightsH.Products))
				r.With(pro(license.FeatureProductInsights)).
					Method(http.MethodGet, "/reports/products/{id}/deliveries", h(insightsH.SellThrough))
				r.With(pro(license.FeatureExpiryTracking)).Method(http.MethodGet, "/inventory/expiring", h(insightsH.Expiring))
				r.With(pro(license.FeatureReceiptArchive)).Method(http.MethodGet, "/sales/{id}/copies", h(salesH.Copies))
				r.With(pro(license.FeaturePeriodReports)).Method(http.MethodGet, "/reports/period", h(salesH.Period))
			})
		})
	})
	return r
}

func requestLogger(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		ww := middleware.NewWrapResponseWriter(w, r.ProtoMajor)
		next.ServeHTTP(ww, r)
		slog.InfoContext(r.Context(), "request",
			"method", r.Method,
			"path", r.URL.Path,
			"status", ww.Status(),
			"duration_ms", time.Since(start).Milliseconds(),
			"request_id", middleware.GetReqID(r.Context()),
		)
	})
}

// port is the port in a listen address like ":8080".
func port(addr string) string {
	if i := strings.LastIndex(addr, ":"); i >= 0 {
		return addr[i+1:]
	}
	return "8080"
}
