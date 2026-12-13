package control

import (
	"context"
	_ "embed"
	"errors"
	"html/template"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// The "Get NK Flow" page: the link a new shop's owner is sent with their
// sign-up code. It greets the shop by name, offers the downloads (the
// Windows installer, which runs the shop's own server so the shop works
// without internet, and the Android apps) and walks through setting up.
//
// The downloads are public: without a sign-up code they don't run a shop.

// Option configures the control plane's HTTP server.
type Option func(*Handler)

// WithDownloads serves the installer and apps found in dir on the Get NK
// Flow page (the newest NKFlowSetup-*.exe, NKFlow-POS-*.apk and
// NKFlow-Inventory-*.apk).
func WithDownloads(dir string) Option { return func(h *Handler) { h.downloads = dir } }

//go:embed portal.html
var portalHTML string

var portalPage = template.Must(template.New("portal").Parse(portalHTML))

// Download is one file offered on the page.
type Download struct {
	Kind    string // windows, pos, inventory
	Name    string
	Size    string
	Version string
}

var downloadKinds = []struct {
	kind   string
	prefix string
	ext    string
}{
	{"windows", "NKFlowSetup-", ".exe"},
	{"pos", "NKFlow-POS-", ".apk"},
	{"inventory", "NKFlow-Inventory-", ".apk"},
}

var safeName = regexp.MustCompile(`^[A-Za-z0-9._-]+\.(exe|apk)$`)

// available lists the newest file of each kind in the downloads folder.
func (hd *Handler) available() map[string]Download {
	out := map[string]Download{}
	if hd.downloads == "" {
		return out
	}
	entries, err := os.ReadDir(hd.downloads)
	if err != nil {
		return out
	}
	type found struct {
		d   Download
		mod time.Time
	}
	best := map[string]found{}
	for _, e := range entries {
		info, err := e.Info()
		if err != nil || e.IsDir() || !safeName.MatchString(e.Name()) {
			continue
		}
		for _, k := range downloadKinds {
			if strings.HasPrefix(e.Name(), k.prefix) && strings.HasSuffix(e.Name(), k.ext) {
				if b, ok := best[k.kind]; !ok || info.ModTime().After(b.mod) {
					best[k.kind] = found{Download{
						Kind:    k.kind,
						Name:    e.Name(),
						Size:    sizeLabel(info.Size()),
						Version: strings.TrimSuffix(strings.TrimPrefix(e.Name(), k.prefix), k.ext),
					}, info.ModTime()}
				}
			}
		}
	}
	for k, b := range best {
		out[k] = b.d
	}
	return out
}

func sizeLabel(n int64) string {
	mb := float64(n) / (1 << 20)
	if mb < 1 {
		return "under 1 MB"
	}
	return strconv.FormatFloat(mb, 'f', 0, 64) + " MB"
}

// Portal is GET /get: the Get NK Flow page.
func (hd *Handler) Portal(w http.ResponseWriter, r *http.Request) {
	files := hd.available()
	var list []Download
	for _, k := range downloadKinds {
		if d, ok := files[k.kind]; ok {
			list = append(list, d)
		}
	}
	sort.SliceStable(list, func(i, j int) bool { return list[i].Kind == "windows" && list[j].Kind != "windows" })
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	_ = portalPage.Execute(w, map[string]any{
		"Downloads": list,
		"Support":   hd.lic.Support,
	})
}

// Download is GET /downloads/{name}: one of the files the page offers.
func (hd *Handler) Download(w http.ResponseWriter, r *http.Request) {
	name := chi.URLParam(r, "name")
	for _, d := range hd.available() {
		if d.Name == name {
			// The server's 30-second write timeout would cut a 60 MB installer
			// off on a slow connection: downloads get half an hour.
			_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(30 * time.Minute))
			w.Header().Set("Content-Disposition", `attachment; filename="`+name+`"`)
			if strings.HasSuffix(name, ".apk") {
				w.Header().Set("Content-Type", "application/vnd.android.package-archive")
			}
			http.ServeFile(w, r, filepath.Join(hd.downloads, name))
			return
		}
	}
	http.NotFound(w, r)
}

// CodeInfo is what the page shows about a sign-up code.
type CodeInfo struct {
	ShopName  string     `json:"shop_name"`
	ExpiresAt time.Time  `json:"expires_at"`
	UsedAt    *time.Time `json:"used_at"`
	Expired   bool       `json:"expired"`
}

// LookupCode finds the shop a sign-up code belongs to, without using it.
func (s *Store) LookupCode(ctx context.Context, codeHash string, now time.Time) (CodeInfo, error) {
	var c CodeInfo
	err := s.pool.QueryRow(ctx, `
		SELECT i.name, c.expires_at, c.used_at FROM signup_codes c JOIN installations i ON i.id = c.installation_id
		WHERE c.code_hash = $1`, codeHash).Scan(&c.ShopName, &c.ExpiresAt, &c.UsedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return c, ErrBadCode
	}
	c.Expired = c.UsedAt == nil && !now.Before(c.ExpiresAt)
	return c, err
}

// LookupCode is POST /control/v1/signup/lookup {"code"}: the Get NK Flow
// page greets the shop by name. Wrong codes are slowed down like
// activations.
func (hd *Handler) LookupCode(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Code string `json:"code"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	key, now := "lookup:"+clientIP(r), hd.now()
	if err := hd.limiter.check(key, now); err != nil {
		return &httpx.Error{Status: http.StatusTooManyRequests, Code: "rate_limited",
			Message: "Too many wrong codes. Wait 15 minutes and try again."}
	}
	code := NormalizeCode(in.Code)
	info, err := hd.store.LookupCode(r.Context(), HashToken(code), now)
	if len(code) != codeLength || errors.Is(err, ErrBadCode) {
		hd.limiter.fail(key, now)
		return &httpx.Error{Status: http.StatusNotFound, Code: "invalid_code",
			Message: "That sign-up code isn't right. Check it, or ask NK Flow for a new one."}
	}
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, info)
}
