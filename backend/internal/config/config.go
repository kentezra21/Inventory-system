// Package config loads API configuration from environment variables.
package config

import (
	"errors"
	"fmt"
	"os"
	"strings"
	"time"
)

// Release builds pin the developer's control plane at build time, so a shop
// can't run without activating or point itself at another control plane:
//
//	go build -ldflags "-X .../internal/config.buildControlURL=https://control.example.com
//	                   -X .../internal/config.buildControlPublicKey=BASE64KEY" ./cmd/api
//
// Development builds leave them empty and read CONTROL_URL and friends.
var (
	buildControlURL       string
	buildControlPublicKey string
)

type Config struct {
	Env               string // "development" or "production"
	Addr              string
	DatabaseURL       string
	JWTSecret         string
	AccessTokenTTL    time.Duration
	RefreshTokenTTL   time.Duration
	CORSOrigins       []string
	SeedOwnerEmail    string
	SeedOwnerPassword string

	// Version is this build's version, reported to the control plane.
	Version string
	// ControlURL is the developer's control plane. Empty runs the shop
	// unmanaged (development only: release builds pin it).
	ControlURL string
	// ControlToken connects the shop by hand. Usually empty: the shop's owner
	// activates with a sign-up code and the token is kept in the database.
	ControlToken string
	// ControlPublicKey verifies the plan the control plane sends (base64).
	// Optional: when empty, the key comes with activation.
	ControlPublicKey string
	// ControlPinned is true in release builds, whose control plane and key
	// are built in and can't be changed by configuration.
	ControlPinned bool
	// Location is the shop's time zone: billing days are counted in it.
	Location *time.Location
}

func Load() (Config, error) {
	cfg := Config{
		Env:               getenv("APP_ENV", "development"),
		Addr:              getenv("HTTP_ADDR", ":8080"),
		DatabaseURL:       os.Getenv("DATABASE_URL"),
		JWTSecret:         os.Getenv("JWT_SECRET"),
		CORSOrigins:       splitList(getenv("CORS_ORIGINS", "*")),
		SeedOwnerEmail:    os.Getenv("SEED_OWNER_EMAIL"),
		SeedOwnerPassword: os.Getenv("SEED_OWNER_PASSWORD"),
		Version:           getenv("APP_VERSION", "dev"),
		ControlURL:        strings.TrimRight(os.Getenv("CONTROL_URL"), "/"),
		ControlToken:      os.Getenv("CONTROL_TOKEN"),
		ControlPublicKey:  strings.TrimSpace(os.Getenv("CONTROL_PUBLIC_KEY")),
	}

	var err error
	if cfg.AccessTokenTTL, err = time.ParseDuration(getenv("ACCESS_TOKEN_TTL", "15m")); err != nil {
		return cfg, fmt.Errorf("ACCESS_TOKEN_TTL: %w", err)
	}
	if cfg.RefreshTokenTTL, err = time.ParseDuration(getenv("REFRESH_TOKEN_TTL", "720h")); err != nil {
		return cfg, fmt.Errorf("REFRESH_TOKEN_TTL: %w", err)
	}

	if cfg.DatabaseURL == "" {
		return cfg, errors.New("DATABASE_URL is required")
	}
	if buildControlURL != "" {
		cfg.ControlURL, cfg.ControlPublicKey, cfg.ControlPinned = strings.TrimRight(buildControlURL, "/"), buildControlPublicKey, true
	}
	if cfg.ControlURL == "" && cfg.ControlToken != "" {
		return cfg, errors.New("CONTROL_TOKEN needs CONTROL_URL")
	}
	if cfg.ControlToken != "" && cfg.ControlPublicKey == "" {
		return cfg, errors.New("CONTROL_PUBLIC_KEY is required with CONTROL_TOKEN: copy it from the console")
	}
	if cfg.Location, err = time.LoadLocation(getenv("SHOP_TIMEZONE", "Africa/Nairobi")); err != nil {
		return cfg, fmt.Errorf("SHOP_TIMEZONE: %w", err)
	}
	if len(cfg.JWTSecret) < 32 {
		return cfg, errors.New("JWT_SECRET must be at least 32 characters")
	}
	return cfg, nil
}

func (c Config) IsProduction() bool { return c.Env == "production" }

func getenv(key, fallback string) string {
	if v, ok := os.LookupEnv(key); ok && v != "" {
		return v
	}
	return fallback
}

func splitList(s string) []string {
	var out []string
	for _, part := range strings.Split(s, ",") {
		if p := strings.TrimSpace(part); p != "" {
			out = append(out, p)
		}
	}
	return out
}
