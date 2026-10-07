// Command api runs the Inventory + POS HTTP API.
package main

import (
	"context"
	"crypto/ed25519"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
	_ "time/tzdata" // the distroless image has no zoneinfo

	"github.com/kentezra21/inventory-system/backend/internal/activation"
	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/config"
	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/entitlement"
	"github.com/kentezra21/inventory-system/backend/internal/license"
	"github.com/kentezra21/inventory-system/backend/internal/server"
)

// serviceName is the Windows service the shop installer registers.
const serviceName = "Dukaflow"

func main() {
	// -config reads settings from a KEY=VALUE file (the Windows installer
	// writes one); the environment still wins over it.
	configFile := flag.String("config", os.Getenv("DUKAFLOW_CONFIG"), "settings file (KEY=VALUE lines)")
	flag.Parse()
	if *configFile != "" {
		if err := config.LoadFile(*configFile); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	}
	closeLog := setupLogging(os.Getenv("LOG_FILE"))
	defer closeLog()

	if isService() {
		// Started by Windows: run until the service is stopped.
		if err := runService(serviceName, run); err != nil {
			slog.Error("fatal", "err", err)
			os.Exit(1)
		}
		return
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if err := run(ctx); err != nil {
		slog.Error("fatal", "err", err)
		os.Exit(1)
	}
}

// setupLogging logs JSON to stdout, or to a file (kept below 10 MB by
// starting afresh) when the server runs as a service with no console.
func setupLogging(path string) func() {
	if path == "" {
		slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
		return func() {}
	}
	if fi, err := os.Stat(path); err == nil && fi.Size() > 10<<20 {
		_ = os.Rename(path, path+".old")
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
		slog.Warn("log file", "err", err)
		return func() {}
	}
	slog.SetDefault(slog.New(slog.NewJSONHandler(f, nil)))
	return func() { _ = f.Close() }
}

func run(ctx context.Context) error {
	cfg, err := config.Load()
	if err != nil {
		return err
	}

	if err := db.Migrate(cfg.DatabaseURL); err != nil {
		return err
	}
	pool, err := db.Connect(ctx, cfg.DatabaseURL)
	if err != nil {
		return err
	}
	defer pool.Close()

	if err := auth.EnsureOwner(ctx, auth.NewStore(pool), cfg.SeedOwnerEmail, cfg.SeedOwnerPassword, cfg.SeedOwnerName); err != nil {
		return err
	}

	// The key licences are verified with: built in (release builds), from
	// CONTROL_PUBLIC_KEY, or received when the shop was activated.
	var pub ed25519.PublicKey
	key := cfg.ControlPublicKey
	if key == "" && cfg.ControlURL != "" {
		link, err := activation.LoadLink(ctx, pool)
		if err != nil {
			return err
		}
		if link != nil {
			key = link.PublicKey
		}
	}
	if key != "" {
		if pub, err = license.ParsePublicKey(key); err != nil {
			return err
		}
	}
	lic := entitlement.NewManager(pool, pub, cfg.Location)
	if err := lic.Load(ctx); err != nil {
		return err
	}
	slog.Info("license", "plan", lic.State().Plan, "billing", lic.State().Billing, "pinned", cfg.ControlPinned)

	srv := &http.Server{
		Addr:              cfg.Addr,
		Handler:           server.New(ctx, cfg, pool, lic),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		IdleTimeout:       120 * time.Second,
		// No WriteTimeout: the dashboard's SSE stream holds connections open.
	}

	errCh := make(chan error, 1)
	go func() {
		slog.Info("listening", "addr", cfg.Addr, "env", cfg.Env)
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
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	return srv.Shutdown(shutdownCtx)
}
