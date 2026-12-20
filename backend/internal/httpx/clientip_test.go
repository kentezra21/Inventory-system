package httpx

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func clientIPOf(t *testing.T, header string, req *http.Request) string {
	t.Helper()
	var got string
	ClientIPFrom(header)(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		got = ClientIP(r)
	})).ServeHTTP(httptest.NewRecorder(), req)
	return got
}

func TestClientIPIgnoresSpoofedHeaders(t *testing.T) {
	req := httptest.NewRequest(http.MethodPost, "/", nil)
	req.RemoteAddr = "192.168.1.30:51000"
	req.Header.Set("True-Client-IP", "1.2.3.4")
	req.Header.Set("X-Real-IP", "1.2.3.4")
	req.Header.Set("X-Forwarded-For", "1.2.3.4")

	if got := clientIPOf(t, "", req); got != "192.168.1.30" {
		t.Fatalf("direct: got %q, want the connection's address", got)
	}
	// From another machine Cloudflare's header counts for nothing; from this
	// one it's cloudflared, passing on the visitor's address.
	req.Header.Set("CF-Connecting-IP", "41.60.1.9")
	if got := clientIPOf(t, "", req); got != "192.168.1.30" {
		t.Fatalf("direct with a made-up CF-Connecting-IP: got %q", got)
	}
	local := httptest.NewRequest(http.MethodPost, "/", nil)
	local.RemoteAddr = "127.0.0.1:52000"
	if got := clientIPOf(t, "", local); got != "127.0.0.1" {
		t.Fatalf("from this PC: got %q", got)
	}
	local.Header.Set("CF-Connecting-IP", "41.60.1.9")
	if got := clientIPOf(t, "", local); got != "41.60.1.9" {
		t.Fatalf("through cloudflared on this PC: got %q, want the visitor's", got)
	}
	req.Header.Del("CF-Connecting-IP")
	if got := clientIPOf(t, "CF-Connecting-IP", req); got != "192.168.1.30" {
		t.Fatalf("behind a proxy, a request without its header: got %q, want the connection's address", got)
	}
	req.Header.Set("CF-Connecting-IP", "41.60.1.2")
	if got := clientIPOf(t, "CF-Connecting-IP", req); got != "41.60.1.2" {
		t.Fatalf("behind a proxy: got %q, want the proxy's header", got)
	}
}
