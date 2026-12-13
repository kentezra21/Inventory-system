package config

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLoadFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "nkflow.env")
	content := bom + "# NK Flow settings\n\nDKF_TEST_A=plain\nDKF_TEST_B = \"quoted value\"\nDKF_TEST_C='single'\nDKF_TEST_KEEP=from-file\n"
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("DKF_TEST_KEEP", "from-env")
	for _, k := range []string{"DKF_TEST_A", "DKF_TEST_B", "DKF_TEST_C"} {
		_ = os.Unsetenv(k)
		t.Cleanup(func() { _ = os.Unsetenv(k) })
	}
	if err := LoadFile(path); err != nil {
		t.Fatal(err)
	}
	for k, want := range map[string]string{
		"DKF_TEST_A": "plain", "DKF_TEST_B": "quoted value", "DKF_TEST_C": "single", "DKF_TEST_KEEP": "from-env",
	} {
		if got := os.Getenv(k); got != want {
			t.Errorf("%s = %q, want %q", k, got, want)
		}
	}
	bad := filepath.Join(t.TempDir(), "bad.env")
	_ = os.WriteFile(bad, []byte("NOT A SETTING\n"), 0o600)
	if err := LoadFile(bad); err == nil {
		t.Fatal("a line without = should fail")
	}
}

func TestPublicURL(t *testing.T) {
	t.Setenv("DATABASE_URL", "postgres://x@localhost/x")
	t.Setenv("JWT_SECRET", "0123456789abcdef0123456789abcdef")
	for in, want := range map[string]string{
		"":                            "",
		" https://duka.example.com/ ": "https://duka.example.com",
		"http://192.168.1.20:8080":    "http://192.168.1.20:8080",
	} {
		t.Setenv("PUBLIC_URL", in)
		cfg, err := Load()
		if err != nil || cfg.PublicURL != want {
			t.Errorf("PUBLIC_URL=%q: got %q, %v; want %q", in, cfg.PublicURL, err, want)
		}
	}
	for _, in := range []string{"duka.example.com", "ftp://duka.example.com", "https://duka.example.com/pos"} {
		t.Setenv("PUBLIC_URL", in)
		if _, err := Load(); err == nil {
			t.Errorf("PUBLIC_URL=%q should be refused", in)
		}
	}
}
