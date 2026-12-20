package webapps

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/go-chi/chi/v5"
)

func TestServesAppsWithInAppRoutes(t *testing.T) {
	dir := t.TempDir()
	for _, app := range Apps {
		_ = os.MkdirAll(filepath.Join(dir, app, "assets"), 0o755)
		_ = os.WriteFile(filepath.Join(dir, app, "index.html"), []byte("<title>"+app+"</title>"), 0o644)
		_ = os.WriteFile(filepath.Join(dir, app, "main.dart.js"), []byte("js-"+app), 0o644)
	}
	r := chi.NewRouter()
	Mount(r, dir)
	r.Method(http.MethodGet, "/api/v1/connect", Connect("8080", "", nil))
	srv := httptest.NewServer(r)
	defer srv.Close()
	client := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}

	get := func(p string) (int, string, http.Header) {
		res, err := client.Get(srv.URL + p)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		b, _ := io.ReadAll(res.Body)
		return res.StatusCode, string(b), res.Header
	}

	if code, body, h := get("/pos/"); code != 200 || !strings.Contains(body, "pos") || h.Get("Cache-Control") != "no-cache" {
		t.Fatalf("/pos/: %d %q %v", code, body, h)
	}
	if code, body, h := get("/inventory/main.dart.js"); code != 200 || body != "js-inventory" || !strings.Contains(h.Get("Cache-Control"), "max-age") {
		t.Fatalf("asset: %d %q", code, body)
	}
	if code, body, _ := get("/pos/today"); code != 200 || !strings.Contains(body, "pos") {
		t.Fatalf("in-app route: %d %q", code, body)
	}
	// Going up out of the app folder is refused, or lands back on the app.
	if code, body, _ := get("/pos/..%2f..%2fsecret"); code != http.StatusBadRequest && !strings.Contains(body, "pos") {
		t.Fatalf("path escape: %d %q", code, body)
	}
	if code, _, h := get("/"); code != http.StatusFound || h.Get("Location") != "/inventory/" {
		t.Fatalf("root: %d %v", code, h)
	}
	if code, _, h := get("/pos"); code != http.StatusMovedPermanently || h.Get("Location") != "/pos/" {
		t.Fatalf("no slash: %d %v", code, h)
	}
	code, body, _ := get("/api/v1/connect")
	var out struct {
		URLs []string `json:"urls"`
		Port string   `json:"port"`
	}
	if code != 200 || json.Unmarshal([]byte(body), &out) != nil || out.Port != "8080" || out.URLs == nil {
		t.Fatalf("connect: %d %s", code, body)
	}
	for _, u := range out.URLs {
		if !strings.HasPrefix(u, "http://") || !strings.HasSuffix(u, ":8080") {
			t.Fatalf("url %q", u)
		}
	}
}

// A hosted shop shows its public address, not the container's private ones.
func TestConnectShowsPublicURL(t *testing.T) {
	rec := httptest.NewRecorder()
	Connect("8080", "https://duka.example.com", func() string { return "https://duka-2.example.com" }).ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/", nil))
	var out struct {
		URLs   []string `json:"urls"`
		Remote string   `json:"remote_url"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil || len(out.URLs) != 1 || out.URLs[0] != "https://duka.example.com" ||
		out.Remote != "https://duka-2.example.com" {
		t.Fatalf("connect: %d %s", rec.Code, rec.Body)
	}
}
