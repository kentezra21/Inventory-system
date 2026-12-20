package httpx

import (
	"net/http"

	"github.com/go-chi/chi/v5/middleware"
)

// ClientIPFrom records each request's client address, for rate limits. With
// header empty it is the connection's own address: right for a server that
// phones and tills reach directly, like a shop's PC. Behind a proxy that sets
// a header on every request, such as CF-Connecting-IP from Cloudflare Tunnel,
// name that header. Only do so when the proxy is the only way in: anyone who
// reaches the server directly could claim any address.
//
// A request without the header (a hosted shop calling the console over the
// server's own network, or the developer over Tailscale) keeps the
// connection's address. That is no weaker: whoever can reach the server
// without the proxy could have sent the header anyway.
//
// Headers a client can send itself (True-Client-IP, X-Real-IP,
// X-Forwarded-For) are never trusted on their own.
func ClientIPFrom(header string) func(http.Handler) http.Handler {
	if header == "" {
		return fromLocalTunnel
	}
	fromHeader := middleware.ClientIPFromHeader(header)
	return func(next http.Handler) http.Handler {
		return middleware.ClientIPFromRemoteAddr(fromHeader(next))
	}
}

// fromLocalTunnel uses the connection's address, except for connections from
// this machine carrying CF-Connecting-IP: those come through cloudflared on
// the shop's PC (see package remote), and the header is the visitor's
// address. Only someone already on the PC could send it themselves.
func fromLocalTunnel(next http.Handler) http.Handler {
	viaTunnel := middleware.ClientIPFromHeader("CF-Connecting-IP")(next)
	return middleware.ClientIPFromRemoteAddr(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if middleware.GetClientIPAddr(r.Context()).IsLoopback() {
			viaTunnel.ServeHTTP(w, r)
			return
		}
		next.ServeHTTP(w, r)
	}))
}

// ClientIP is the address ClientIPFrom recorded, or "unknown" when there is
// none. Unknown requests share one rate limit, so they can't dodge it.
func ClientIP(r *http.Request) string {
	if ip := middleware.GetClientIP(r.Context()); ip != "" {
		return ip
	}
	return "unknown"
}
