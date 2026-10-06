// Package config loads API configuration from environment variables.
package config

import (
	"errors"
	"fmt"
	"os"
	"strings"
	"time"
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
	// ControlURL and ControlToken point this shop at the developer's control
	// plane. Both empty means no heartbeats are sent.
	ControlURL   string
	ControlToken string
	// ControlPublicKey verifies the plan the control plane sends (base64, as
	// the console shows it). Required with CONTROL_URL.
	ControlPublicKey string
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
	if (cfg.ControlURL == "") != (cfg.ControlToken == "") {
		return cfg, errors.New("set both CONTROL_URL and CONTROL_TOKEN, or neither")
	}
	if cfg.ControlURL != "" && cfg.ControlPublicKey == "" {
		return cfg, errors.New("CONTROL_PUBLIC_KEY is required with CONTROL_URL: copy it from the console")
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
