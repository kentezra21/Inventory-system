// Command control runs the developer's control plane: it monitors every
// shop's API, keeps uptime and usage history, collects app errors and sends
// down/up alerts to the developer's phone.
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"
	_ "time/tzdata" // the distroless image has no zoneinfo

	"github.com/kentezra21/inventory-system/backend/controlmigrations"
	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/control"
	"github.com/kentezra21/inventory-system/backend/internal/db"
)

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
	if err := run(); err != nil {
		slog.Error("fatal", "err", err)
		os.Exit(1)
	}
}

type config struct {
	addr, databaseURL, jwtSecret string
	devEmail, devPassword        string
	ntfyURL, ntfyToken           string
	support                      string
	location                     *time.Location
	downAfter                    time.Duration
	cors                         []string
}

func load() (config, error) {
	c := config{
		addr:        getenv("HTTP_ADDR", ":8090"),
		databaseURL: os.Getenv("CONTROL_DATABASE_URL"),
		jwtSecret:   os.Getenv("CONTROL_JWT_SECRET"),
		devEmail:    os.Getenv("CONTROL_DEV_EMAIL"),
		devPassword: os.Getenv("CONTROL_DEV_PASSWORD"),
		ntfyURL:     strings.TrimSpace(os.Getenv("CONTROL_NTFY_URL")),
		ntfyToken:   os.Getenv("CONTROL_NTFY_TOKEN"),
		support:     getenv("CONTROL_SUPPORT_CONTACT", "Call or WhatsApp +260774128598 or +260967380230"),
	}
	for _, o := range strings.Split(getenv("CORS_ORIGINS", "*"), ",") {
		if o = strings.TrimSpace(o); o != "" {
			c.cors = append(c.cors, o)
		}
	}
	var err error
	if c.downAfter, err = time.ParseDuration(getenv("CONTROL_DOWN_AFTER", "3m")); err != nil {
		return c, fmt.Errorf("CONTROL_DOWN_AFTER: %w", err)
	}
	if c.location, err = time.LoadLocation(getenv("CONTROL_TIMEZONE", "Africa/Nairobi")); err != nil {
		return c, fmt.Errorf("CONTROL_TIMEZONE: %w", err)
	}
	if c.downAfter < time.Minute {
		return c, errors.New("CONTROL_DOWN_AFTER must be at least 1m: shops send a heartbeat every minute")
	}
	if c.databaseURL == "" {
		return c, errors.New("CONTROL_DATABASE_URL is required")
	}
	if len(c.jwtSecret) < 32 {
		return c, errors.New("CONTROL_JWT_SECRET must be at least 32 characters")
	}
	return c, nil
}

func run() error {
	cfg, err := load()
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	if err := db.EnsureDatabase(ctx, cfg.databaseURL); err != nil {
		return fmt.Errorf("create control database: %w", err)
	}
	if err := db.MigrateFS(cfg.databaseURL, controlmigrations.FS); err != nil {
		return err
	}
	pool, err := db.Connect(ctx, cfg.databaseURL)
	if err != nil {
		return err
	}
	defer pool.Close()

	store := control.NewStore(pool).WithLocation(cfg.location)
	key, err := store.SigningKey(ctx)
	if err != nil {
		return fmt.Errorf("signing key: %w", err)
	}
	slog.Info("entitlement signing key ready", "public_key", control.PublicKey(key))
	if err := ensureDeveloper(ctx, store, cfg.devEmail, cfg.devPassword); err != nil {
		return err
	}

	var notifier control.Notifier = control.LogNotifier{}
	if cfg.ntfyURL != "" {
		notifier = control.NewNtfy(cfg.ntfyURL, cfg.ntfyToken)
	} else {
		slog.Warn("CONTROL_NTFY_URL is not set: down alerts will only be logged")
	}
	go control.NewMonitor(store, notifier, cfg.downAfter).Run(ctx)

	opts := []control.Option{
		control.WithDownloads(os.Getenv("CONTROL_DOWNLOADS_DIR")),
		control.WithTrustedIPHeader(strings.TrimSpace(os.Getenv("TRUSTED_IP_HEADER"))),
	}
	// Remote addresses for shops that run their own server (see
	// internal/control/remote.go): all four, or none.
	cf := map[string]string{}
	for _, k := range []string{"CONTROL_CLOUDFLARE_API_TOKEN", "CONTROL_CLOUDFLARE_ACCOUNT_ID", "CONTROL_CLOUDFLARE_ZONE_ID", "CONTROL_SHOP_DOMAIN"} {
		if v := strings.TrimSpace(os.Getenv(k)); v != "" {
			cf[k] = v
		}
	}
	switch len(cf) {
	case 4:
		opts = append(opts, control.WithRemoteAddresses(control.NewCloudflare(cf["CONTROL_CLOUDFLARE_API_TOKEN"],
			cf["CONTROL_CLOUDFLARE_ACCOUNT_ID"], cf["CONTROL_CLOUDFLARE_ZONE_ID"], cf["CONTROL_SHOP_DOMAIN"])))
		slog.Info("remote addresses on", "domain", cf["CONTROL_SHOP_DOMAIN"])
	case 0:
		slog.Warn("CONTROL_CLOUDFLARE_* is not set: shops get no remote address")
	default:
		return errors.New("remote addresses need all of CONTROL_CLOUDFLARE_API_TOKEN, CONTROL_CLOUDFLARE_ACCOUNT_ID, CONTROL_CLOUDFLARE_ZONE_ID and CONTROL_SHOP_DOMAIN")
	}
	if path := strings.TrimSpace(os.Getenv("CONTROL_FIREBASE_KEY")); path != "" {
		fcm, err := control.LoadFCM(path)
		if err != nil {
			return fmt.Errorf("CONTROL_FIREBASE_KEY: %w", err)
		}
		opts = append(opts, control.WithPusher(fcm))
		slog.Info("phone alerts on", "firebase_project", fcm.ProjectID())
	} else {
		slog.Warn("CONTROL_FIREBASE_KEY is not set: shops' low-stock phone alerts won't be sent")
	}

	srv := &http.Server{
		Addr: cfg.addr,
		Handler: control.NewServer(pool, store, control.NewTokens(cfg.jwtSecret, 12*time.Hour), notifier,
			control.LicenseConfig{Key: key, Support: cfg.support, Location: cfg.location}, cfg.cors, opts...),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       120 * time.Second,
	}
	errCh := make(chan error, 1)
	go func() {
		slog.Info("control plane listening", "addr", cfg.addr, "down_after", cfg.downAfter.String())
		errCh <- srv.ListenAndServe()
	}()
	select {
	case err := <-errCh:
		if !errors.Is(err, http.ErrServerClosed) {
			return err
		}
	case <-ctx.Done():
		slog.Info("shutting down")
	}
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return srv.Shutdown(shutdownCtx)
}

// ensureDeveloper creates the first developer account when there is none.
func ensureDeveloper(ctx context.Context, store *control.Store, email, password string) error {
	n, err := store.CountDevelopers(ctx)
	if err != nil || n > 0 {
		return err
	}
	if email == "" || password == "" {
		slog.Warn("no developer account yet: set CONTROL_DEV_EMAIL and CONTROL_DEV_PASSWORD and restart")
		return nil
	}
	if len(password) < 12 {
		return errors.New("CONTROL_DEV_PASSWORD must be at least 12 characters")
	}
	hash, err := auth.HashPassword(password)
	if err != nil {
		return err
	}
	if err := store.CreateDeveloper(ctx, email, "Developer", hash); err != nil {
		return err
	}
	slog.Info("created developer account", "email", email)
	return nil
}

func getenv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
