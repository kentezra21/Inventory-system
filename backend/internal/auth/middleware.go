package auth

import (
	"context"
	"net/http"
	"slices"
	"strings"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// Principal is the authenticated caller attached to the request context.
type Principal struct {
	UserID uuid.UUID
	Role   Role
}

type ctxKey struct{}

func WithPrincipal(ctx context.Context, p Principal) context.Context {
	return context.WithValue(ctx, ctxKey{}, p)
}

func PrincipalFrom(ctx context.Context) (Principal, bool) {
	p, ok := ctx.Value(ctxKey{}).(Principal)
	return p, ok
}

// Authenticate requires a valid "Authorization: Bearer <access token>" header.
func Authenticate(tokens *TokenService) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			raw, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
			if !ok || raw == "" {
				httpx.WriteError(w, r, httpx.Unauthorized("missing bearer token"))
				return
			}
			p, err := tokens.ParseAccess(raw)
			if err != nil {
				httpx.WriteError(w, r, httpx.Unauthorized("invalid or expired token"))
				return
			}
			next.ServeHTTP(w, r.WithContext(WithPrincipal(r.Context(), p)))
		})
	}
}

// AuthenticateStream is Authenticate for the event stream: it also accepts a
// stream token in the "token" query parameter, for browsers' EventSource.
func AuthenticateStream(tokens *TokenService) func(http.Handler) http.Handler {
	header := Authenticate(tokens)
	return func(next http.Handler) http.Handler {
		withHeader := header(next)
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			raw := r.URL.Query().Get("token")
			if raw == "" {
				withHeader.ServeHTTP(w, r)
				return
			}
			p, err := tokens.ParseStream(raw)
			if err != nil {
				httpx.WriteError(w, r, httpx.Unauthorized("invalid or expired stream token"))
				return
			}
			next.ServeHTTP(w, r.WithContext(WithPrincipal(r.Context(), p)))
		})
	}
}

// RequireRole allows the request through only if the caller has one of roles.
// It must run after Authenticate.
func RequireRole(roles ...Role) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			p, ok := PrincipalFrom(r.Context())
			if !ok {
				httpx.WriteError(w, r, httpx.Unauthorized("not authenticated"))
				return
			}
			if !slices.Contains(roles, p.Role) {
				httpx.WriteError(w, r, httpx.Forbidden("your role cannot perform this action"))
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}
