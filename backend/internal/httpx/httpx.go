// Package httpx holds small HTTP helpers shared by all handlers: JSON
// encoding, typed API errors and request decoding.
package httpx

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
)

const maxBodyBytes = 1 << 20

// Error is an error with an HTTP status and a stable machine-readable code.
type Error struct {
	Status  int    `json:"-"`
	Code    string `json:"code"`
	Message string `json:"message"`
}

func (e *Error) Error() string { return e.Code + ": " + e.Message }

func BadRequest(msg string) *Error   { return &Error{http.StatusBadRequest, "bad_request", msg} }
func Unauthorized(msg string) *Error { return &Error{http.StatusUnauthorized, "unauthorized", msg} }
func Forbidden(msg string) *Error    { return &Error{http.StatusForbidden, "forbidden", msg} }
func NotFound(msg string) *Error     { return &Error{http.StatusNotFound, "not_found", msg} }
func Conflict(msg string) *Error     { return &Error{http.StatusConflict, "conflict", msg} }

// HandlerFunc is an http handler that may return an error; errors are
// rendered as JSON by ServeHTTP.
type HandlerFunc func(w http.ResponseWriter, r *http.Request) error

func (h HandlerFunc) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if err := h(w, r); err != nil {
		WriteError(w, r, err)
	}
}

func JSON(w http.ResponseWriter, status int, v any) error {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if v == nil {
		return nil
	}
	return json.NewEncoder(w).Encode(v)
}

func WriteError(w http.ResponseWriter, r *http.Request, err error) {
	var apiErr *Error
	if !errors.As(err, &apiErr) {
		slog.ErrorContext(r.Context(), "unhandled error", "err", err, "path", r.URL.Path)
		apiErr = &Error{http.StatusInternalServerError, "internal", "internal server error"}
	}
	_ = JSON(w, apiErr.Status, map[string]*Error{"error": apiErr})
}

// Decode reads a JSON body into v, rejecting unknown fields and oversized bodies.
func Decode(r *http.Request, v any) error {
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		return BadRequest(fmt.Sprintf("invalid JSON body: %v", err))
	}
	return nil
}
