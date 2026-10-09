package control

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
)

func TestGetNKFlowPage(t *testing.T) {
	pool := testPool(t)
	s := NewStore(pool)
	ctx := context.Background()
	_, hash, err := NewInstallationToken()
	if err != nil {
		t.Fatal(err)
	}
	name := "Portal Shop " + uuid.NewString()[:6]
	id, err := s.CreateInstallation(ctx, name, "", hash)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = s.DeleteInstallation(context.Background(), id) })
	code, codeHash, hint, err := NewSignupCode()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.NewCode(ctx, id, codeHash, hint, time.Now()); err != nil {
		t.Fatal(err)
	}

	dir := t.TempDir()
	for _, f := range []string{"NKFlowSetup-1.0.0.exe", "NKFlowSetup-1.1.0.exe", "NKFlow-POS-1.1.0.apk", "notes.txt"} {
		if err := os.WriteFile(filepath.Join(dir, f), []byte("x"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	// The newer installer wins.
	old := time.Now().Add(-time.Hour)
	_ = os.Chtimes(filepath.Join(dir, "NKFlowSetup-1.0.0.exe"), old, old)

	srv := httptest.NewServer(NewServer(pool, s, NewTokens(strings.Repeat("k", 32), time.Hour), &recorder{},
		LicenseConfig{Support: "Call 0700 000 000"}, []string{"*"}, WithDownloads(dir)))
	t.Cleanup(srv.Close)

	res, err := http.Get(srv.URL + "/get?code=" + code)
	if err != nil {
		t.Fatal(err)
	}
	page, _ := io.ReadAll(res.Body)
	res.Body.Close()
	for _, want := range []string{"NKFlowSetup-1.1.0.exe", "NKFlow-POS-1.1.0.apk", "Call 0700 000 000"} {
		if !strings.Contains(string(page), want) {
			t.Errorf("page lacks %q", want)
		}
	}
	if strings.Contains(string(page), "NKFlowSetup-1.0.0.exe") || strings.Contains(string(page), "notes.txt") {
		t.Error("page offers an old or unrelated file")
	}

	if res, _ := http.Get(srv.URL + "/downloads/NKFlowSetup-1.1.0.exe"); res.StatusCode != 200 {
		t.Fatalf("download: %d", res.StatusCode)
	}
	for _, bad := range []string{"notes.txt", "..%2F..%2Fetc%2Fpasswd", "NKFlowSetup-1.0.0.exe"} {
		if res, _ := http.Get(srv.URL + "/downloads/" + bad); res.StatusCode != 404 {
			t.Fatalf("download %s: %d", bad, res.StatusCode)
		}
	}

	lookup := func(c string) (int, map[string]any) {
		b, _ := json.Marshal(map[string]string{"code": c})
		res, err := http.Post(srv.URL+"/control/v1/signup/lookup", "application/json", bytes.NewReader(b))
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		out := map[string]any{}
		_ = json.NewDecoder(res.Body).Decode(&out)
		return res.StatusCode, out
	}
	if status, info := lookup(strings.ToLower(code)); status != 200 || info["shop_name"] != name || info["used_at"] != nil {
		t.Fatalf("lookup: %d %v", status, info)
	}
	if status, _ := lookup("AAAA-AAAA-AAAA"); status != 404 {
		t.Fatalf("wrong code: %d", status)
	}
	// Looking a code up doesn't use it.
	if _, _, err := s.Activate(ctx, codeHash, hash+"x", "test", time.Now()); err != nil {
		t.Fatalf("activate after lookup: %v", err)
	}
}
