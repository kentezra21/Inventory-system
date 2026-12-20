// Package webapps serves the POS and Inventory web apps from the shop's own
// server, so the shop's PC, tablets and phones on its Wi-Fi open them at
// http://<server>:8080/pos/ and /inventory/ without installing anything.
package webapps

import (
	"net"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// Apps are the folders under the web directory, each a Flutter web build
// made with --base-href /<name>/.
var Apps = []string{"pos", "inventory"}

// Mount serves each app under /<name>/ from dir/<name>, falling back to its
// index.html for in-app routes, and sends / to the Inventory app. Files are
// compressed: phones on a weak Wi-Fi load the apps several times faster.
func Mount(r chi.Router, dir string) {
	r = r.With(middleware.Compress(5, "text/html", "text/css", "application/javascript", "text/javascript",
		"application/json", "application/wasm", "image/svg+xml"))
	for _, app := range Apps {
		root := filepath.Join(dir, app)
		prefix := "/" + app + "/"
		r.Get("/"+app, func(w http.ResponseWriter, req *http.Request) {
			http.Redirect(w, req, prefix, http.StatusMovedPermanently)
		})
		r.Get(prefix+"*", func(w http.ResponseWriter, req *http.Request) {
			serve(w, req, root, strings.TrimPrefix(req.URL.Path, prefix))
		})
	}
	r.Get("/", func(w http.ResponseWriter, req *http.Request) {
		http.Redirect(w, req, "/inventory/", http.StatusFound)
	})
}

// noCache are files that must be fetched fresh, so an update shows on the
// next reload.
var noCache = map[string]bool{
	"index.html": true, "flutter_service_worker.js": true, "flutter_bootstrap.js": true,
	"version.json": true, "manifest.json": true,
}

func serve(w http.ResponseWriter, r *http.Request, root, rel string) {
	clean := path.Clean("/" + rel)[1:]
	file := filepath.Join(root, filepath.FromSlash(clean))
	if fi, err := os.Stat(file); clean == "" || err != nil || fi.IsDir() {
		// An in-app route (/pos/today): the app's page handles it.
		file, clean = filepath.Join(root, "index.html"), "index.html"
	}
	if noCache[path.Base(clean)] {
		w.Header().Set("Cache-Control", "no-cache")
	} else {
		w.Header().Set("Cache-Control", "public, max-age=86400")
	}
	http.ServeFile(w, r, file)
}

// Connect is GET /api/v1/connect: the addresses phones and tablets on the
// shop's network can reach this server at, for the "Connect a phone" QR code.
// A hosted shop has one, publicURL; its machine's own addresses are private
// to the server it runs on. remote_url, when the shop has one, opens it from
// anywhere (see package remote).
func Connect(port, publicURL string, remoteURL func() string) httpx.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) error {
		urls := []string{}
		if publicURL != "" {
			urls = append(urls, publicURL)
		} else {
			for _, ip := range lanAddresses() {
				urls = append(urls, "http://"+net.JoinHostPort(ip, port))
			}
		}
		out := map[string]any{"urls": urls, "port": port}
		if remoteURL != nil {
			if u := remoteURL(); u != "" {
				out["remote_url"] = u
			}
		}
		return httpx.JSON(w, http.StatusOK, out)
	}
}

// lanAddresses are this machine's private IPv4 addresses (Wi-Fi and
// Ethernet), best guesses first.
func lanAddresses() []string {
	var out []string
	ifaces, _ := net.Interfaces()
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		name := strings.ToLower(iface.Name)
		if strings.Contains(name, "vethernet") || strings.Contains(name, "docker") || strings.Contains(name, "wsl") ||
			strings.Contains(name, "virtualbox") || strings.Contains(name, "vmware") {
			continue // virtual adapters phones can't reach
		}
		addrs, _ := iface.Addrs()
		for _, a := range addrs {
			ipnet, ok := a.(*net.IPNet)
			if !ok {
				continue
			}
			if ip4 := ipnet.IP.To4(); ip4 != nil && ip4.IsPrivate() {
				out = append(out, ip4.String())
			}
		}
	}
	// 192.168.x.x is what home and shop routers hand out; list those first.
	sort.SliceStable(out, func(i, j int) bool {
		return strings.HasPrefix(out[i], "192.168.") && !strings.HasPrefix(out[j], "192.168.")
	})
	return out
}
