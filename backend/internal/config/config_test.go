package config

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLoadFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "dukaflow.env")
	content := bom + "# Dukaflow settings\n\nDKF_TEST_A=plain\nDKF_TEST_B = \"quoted value\"\nDKF_TEST_C='single'\nDKF_TEST_KEEP=from-file\n"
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
