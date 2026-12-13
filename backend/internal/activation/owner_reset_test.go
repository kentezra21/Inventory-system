package activation

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

func TestRedeemOwnerReset(t *testing.T) {
	control := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/control/v1/ingest/owner-reset" || r.Header.Get("Authorization") != "Bearer dkf_shop" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		var in struct{ Code string }
		_ = json.NewDecoder(r.Body).Decode(&in)
		switch in.Code {
		case "GOOD":
			w.WriteHeader(http.StatusNoContent)
		case "OLD":
			_ = httpx.JSON(w, http.StatusGone, map[string]any{"error": map[string]string{
				"code": "code_expired", "message": "That reset code has expired."}})
		default:
			_ = httpx.JSON(w, http.StatusBadRequest, map[string]any{"error": map[string]string{
				"code": "invalid_code", "message": "That reset code isn’t right."}})
		}
	}))
	t.Cleanup(control.Close)
	ctx := context.Background()
	connected := func(url, token string) *Service {
		s := New(nil, nil, url, token, nil, "test", nil)
		if err := s.Start(ctx); err != nil {
			t.Fatal(err)
		}
		return s
	}
	code := func(err error) string {
		var e *httpx.Error
		if errors.As(err, &e) {
			if e.Status == http.StatusUnauthorized {
				t.Errorf("%s answered 401, which the apps take for an ended session", e.Code)
			}
			return e.Code
		}
		return ""
	}

	s := connected(control.URL, "dkf_shop")
	if err := s.RedeemOwnerReset(ctx, "GOOD"); err != nil {
		t.Fatalf("right code: %v", err)
	}
	for in, want := range map[string]string{"WRONG": "invalid_code", "OLD": "code_expired"} {
		if got := code(s.RedeemOwnerReset(ctx, in)); got != want {
			t.Errorf("%s: %q, want %q", in, got, want)
		}
	}
	if got := code(connected(control.URL, "dkf_revoked").RedeemOwnerReset(ctx, "GOOD")); got != "not_connected" {
		t.Errorf("a disconnected shop: %q", got)
	}
	if got := code(New(nil, nil, "", "", nil, "test", nil).RedeemOwnerReset(ctx, "GOOD")); got != "not_connected" {
		t.Errorf("no control plane: %q", got)
	}
	if got := code(connected("http://127.0.0.1:1", "dkf_shop").RedeemOwnerReset(ctx, "GOOD")); got != "control_unreachable" {
		t.Errorf("control plane down: %q", got)
	}
}
