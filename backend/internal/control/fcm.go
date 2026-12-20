package control

import (
	"bytes"
	"context"
	"crypto/rsa"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/golang-jwt/jwt/v5"

	"github.com/kentezra21/inventory-system/backend/internal/license"
)

// PushMessage is one notification, sent to each of Tokens.
type PushMessage struct {
	Tokens []string          `json:"tokens"`
	Title  string            `json:"title"`
	Body   string            `json:"body"`
	Tag    string            `json:"tag"`
	Data   map[string]string `json:"data"`
	// Kind is "stock" (or empty, from shops older than sales alerts) or
	// "sales": the plan feature it needs and the phone's channel.
	Kind string `json:"kind"`
}

// pushKinds are each kind of alert's plan feature, its Android notification
// channel (the app creates both), and what the shop is told on a plan
// without it.
var pushKinds = map[string]struct {
	feature license.Feature
	channel string
	upsell  string
}{
	"stock": {license.FeatureLowStockPush, "stock_alerts", "Low-stock phone alerts are part of NK Flow Pro."},
	"sales": {license.FeatureSalesPush, "sales_alerts", "Sales phone alerts are part of NK Flow Pro."},
}

// PushResult says how many phones got it, and which tokens are dead (the
// app was removed or its data cleared); shops forget those.
type PushResult struct {
	Configured bool     `json:"configured"`
	Sent       int      `json:"sent"`
	Invalid    []string `json:"invalid"`
}

// Pusher delivers notifications to phones.
type Pusher interface {
	Push(ctx context.Context, m PushMessage) (PushResult, error)
}

// FCM sends through Firebase Cloud Messaging's HTTP v1 API, signing in with
// a service account (Firebase console → Project settings → Service accounts
// → Generate new private key).
type FCM struct {
	projectID   string
	clientEmail string
	tokenURI    string
	key         *rsa.PrivateKey
	client      *http.Client
	// sendURL is FCM's endpoint; tests point it elsewhere.
	sendURL string

	mu      sync.Mutex
	access  string
	expires time.Time
}

type serviceAccount struct {
	Type        string `json:"type"`
	ProjectID   string `json:"project_id"`
	PrivateKey  string `json:"private_key"`
	ClientEmail string `json:"client_email"`
	TokenURI    string `json:"token_uri"`
}

// LoadFCM reads a service account key file.
func LoadFCM(path string) (*FCM, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return NewFCM(raw)
}

// NewFCM builds a sender from a service account key's JSON.
func NewFCM(serviceAccountJSON []byte) (*FCM, error) {
	var sa serviceAccount
	if err := json.Unmarshal(serviceAccountJSON, &sa); err != nil {
		return nil, fmt.Errorf("firebase key: %w", err)
	}
	if sa.Type != "service_account" || sa.ProjectID == "" || sa.ClientEmail == "" || sa.PrivateKey == "" {
		return nil, errors.New("firebase key: not a service account key (download one from Project settings → Service accounts)")
	}
	key, err := jwt.ParseRSAPrivateKeyFromPEM([]byte(sa.PrivateKey))
	if err != nil {
		return nil, fmt.Errorf("firebase key: %w", err)
	}
	if sa.TokenURI == "" {
		sa.TokenURI = "https://oauth2.googleapis.com/token"
	}
	return &FCM{
		projectID: sa.ProjectID, clientEmail: sa.ClientEmail, tokenURI: sa.TokenURI, key: key,
		client:  &http.Client{Timeout: 20 * time.Second},
		sendURL: "https://fcm.googleapis.com/v1/projects/" + sa.ProjectID + "/messages:send",
	}, nil
}

// ProjectID is the Firebase project the key belongs to.
func (f *FCM) ProjectID() string { return f.projectID }

// token returns an OAuth access token for FCM, signing in again shortly
// before the current one expires.
func (f *FCM) token(ctx context.Context) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	now := time.Now()
	if f.access != "" && now.Before(f.expires.Add(-2*time.Minute)) {
		return f.access, nil
	}
	assertion, err := jwt.NewWithClaims(jwt.SigningMethodRS256, jwt.MapClaims{
		"iss":   f.clientEmail,
		"scope": "https://www.googleapis.com/auth/firebase.messaging",
		"aud":   f.tokenURI,
		"iat":   now.Unix(),
		"exp":   now.Add(time.Hour).Unix(),
	}).SignedString(f.key)
	if err != nil {
		return "", err
	}
	form := url.Values{"grant_type": {"urn:ietf:params:oauth:grant-type:jwt-bearer"}, "assertion": {assertion}}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, f.tokenURI, strings.NewReader(form.Encode()))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	res, err := f.client.Do(req)
	if err != nil {
		return "", err
	}
	defer res.Body.Close()
	var out struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int    `json:"expires_in"`
		Error       string `json:"error_description"`
	}
	if err := json.NewDecoder(res.Body).Decode(&out); err != nil {
		return "", err
	}
	if res.StatusCode != http.StatusOK || out.AccessToken == "" {
		return "", fmt.Errorf("firebase sign-in: %s %s", res.Status, out.Error)
	}
	f.access, f.expires = out.AccessToken, now.Add(time.Duration(out.ExpiresIn)*time.Second)
	return f.access, nil
}

// Push sends m to each token. A failure for one phone doesn't stop the rest.
func (f *FCM) Push(ctx context.Context, m PushMessage) (PushResult, error) {
	res := PushResult{Configured: true}
	access, err := f.token(ctx)
	if err != nil {
		return res, err
	}
	var lastErr error
	for _, t := range m.Tokens {
		dead, err := f.send(ctx, access, t, m)
		switch {
		case dead:
			res.Invalid = append(res.Invalid, t)
		case err != nil:
			lastErr = err
		default:
			res.Sent++
		}
	}
	if res.Sent == 0 && lastErr != nil {
		return res, lastErr
	}
	return res, nil
}

func (f *FCM) send(ctx context.Context, access, token string, m PushMessage) (dead bool, err error) {
	kind, ok := pushKinds[m.Kind]
	if !ok {
		kind = pushKinds["stock"]
	}
	notification := map[string]any{"channel_id": kind.channel}
	if m.Tag != "" {
		notification["tag"] = m.Tag
	}
	body, err := json.Marshal(map[string]any{"message": map[string]any{
		"token":        token,
		"notification": map[string]string{"title": m.Title, "body": m.Body},
		"data":         m.Data,
		"android":      map[string]any{"priority": "high", "notification": notification},
		"apns":         map[string]any{"payload": map[string]any{"aps": map[string]any{"sound": "default"}}},
	}})
	if err != nil {
		return false, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, f.sendURL, bytes.NewReader(body))
	if err != nil {
		return false, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+access)
	res, err := f.client.Do(req)
	if err != nil {
		return false, err
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusOK {
		return false, nil
	}
	detail, _ := io.ReadAll(io.LimitReader(res.Body, 4096))
	// UNREGISTERED (404) or a malformed token (400): this phone won't get anything again.
	if res.StatusCode == http.StatusNotFound || bytes.Contains(detail, []byte("UNREGISTERED")) ||
		(res.StatusCode == http.StatusBadRequest && bytes.Contains(detail, []byte("registration token"))) {
		return true, nil
	}
	return false, fmt.Errorf("firebase: %s %s", res.Status, bytes.TrimSpace(detail))
}
