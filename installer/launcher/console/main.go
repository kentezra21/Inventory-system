//go:build windows

// Command console opens the NK Flow Console in its own window on the
// developer's PC. It serves the built web app (the web folder next to the
// program) on localhost, at the one address the control plane accepts
// requests from, and stops when the window closes.
//
// scripts/install-console.ps1 builds it and puts a shortcut on the desktop.
package main

import (
	"mime"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
	"unsafe"

	webview2 "github.com/jchv/go-webview2"
	"golang.org/x/sys/windows"
)

// Set at build time.
var (
	// controlURL is the control plane's private address (its tailnet name).
	controlURL = "http://localhost:8090"
	// port is part of the origin in the control plane's CORS_ORIGINS.
	port = "5199"
)

// iconID is the icon resource mkres writes.
const iconID = 1

func main() {
	exe, err := os.Executable()
	if err != nil {
		return
	}
	web := filepath.Join(filepath.Dir(exe), "web")
	url := "http://localhost:" + port + "/"

	w := window(exe)
	if w == nil {
		// No WebView2: use the browser, and keep serving.
		for !serve(web) {
			time.Sleep(2 * time.Second)
		}
		_ = exec.Command("rundll32", "url.dll,FileProtocolHandler", url).Start()
		select {}
	}
	defer w.Destroy()
	const swMaximize = 3
	windows.NewLazySystemDLL("user32.dll").NewProc("ShowWindow").Call(uintptr(unsafe.Pointer(w.Window())), swMaximize)

	w.SetHtml(page(`<div class="s"></div><div>Connecting to your console…</div>`))
	go func() {
		if !serve(web) {
			w.Dispatch(func() { w.SetHtml(page(busy)) })
			for !serve(web) {
				time.Sleep(2 * time.Second)
			}
		}
		if !reachable() {
			w.Dispatch(func() { w.SetHtml(page(offline)) })
			for !reachable() {
				time.Sleep(2 * time.Second)
			}
		}
		w.Dispatch(func() { w.Navigate(url) })
	}()
	w.Run()
}

// window opens the window, or returns nil without WebView2. While the last
// window's WebView2 is still shutting down a new one can be refused, which
// the library answers with a panic: start again, up to three times, then
// do without.
func window(exe string) (w webview2.WebView) {
	const tries = "NKFLOW_CONSOLE_TRIES"
	defer func() {
		if recover() == nil {
			return
		}
		n := len(os.Getenv(tries))
		if n >= 3 {
			w = nil
			return
		}
		time.Sleep(2 * time.Second)
		again := exec.Command(exe)
		again.Env = append(os.Environ(), tries+"="+strings.Repeat("x", n+1))
		if again.Start() == nil {
			os.Exit(0)
		}
	}()
	return webview2.NewWithOptions(webview2.WebViewOptions{
		DataPath:  filepath.Join(os.Getenv("LOCALAPPDATA"), "NKFlow", "ConsoleWebView2"),
		AutoFocus: true,
		WindowOptions: webview2.WindowOptions{
			Title:  "NK Flow Console",
			Width:  1280,
			Height: 800,
			IconId: iconID,
			Center: true,
		},
	})
}

// served marks this program's replies, to tell another console window from
// a different program on the same port.
const served = "X-NK-Flow-Console"

// serve hands out the web app, and reports whether it's being served: by
// this program, or by another console window already open. False means a
// different program has the port, such as `flutter run --web-port 5199`.
func serve(dir string) bool {
	// Windows keeps file types in the registry, where other programs change them.
	for ext, kind := range map[string]string{".js": "text/javascript", ".mjs": "text/javascript", ".wasm": "application/wasm", ".json": "application/json"} {
		_ = mime.AddExtensionType(ext, kind)
	}
	l, err := net.Listen("tcp", "127.0.0.1:"+port)
	if err != nil {
		client := http.Client{Timeout: 3 * time.Second}
		res, err := client.Get("http://127.0.0.1:" + port + "/")
		if err != nil {
			return false
		}
		res.Body.Close()
		return res.Header.Get(served) != ""
	}
	files := http.FileServer(http.Dir(dir))
	go http.Serve(l, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-cache")
		w.Header().Set(served, "1")
		files.ServeHTTP(w, r)
	}))
	return true
}

func reachable() bool {
	client := http.Client{Timeout: 8 * time.Second}
	res, err := client.Get(strings.TrimRight(controlURL, "/") + "/healthz")
	if err != nil {
		return false
	}
	res.Body.Close()
	return res.StatusCode == http.StatusOK
}

const busy = `<div class="s"></div><h2>The console is already running somewhere else</h2>
<div>Close the PowerShell window where it was started with “flutter run”, and its Chrome window.</div>
<div>This opens by itself once that’s closed.</div>`

const offline = `<div class="s"></div><h2>Can’t reach your console</h2>
<div>Check that Tailscale is connected (its icon is near the clock) and that this PC is online.</div>
<div>This opens by itself once it’s reachable.</div>`

func page(body string) string {
	return `<!doctype html><html><head><meta charset="utf-8"><style>
html,body{height:100%;margin:0;font-family:"Segoe UI",sans-serif;background:#f6f7f9;color:#334155}
body{display:flex;align-items:center;justify-content:center;flex-direction:column;gap:12px;text-align:center}
h2{margin:8px 0 0}
.s{width:36px;height:36px;border:4px solid #cbd5e1;border-top-color:#0f766e;border-radius:50%;animation:r 1s linear infinite}
@keyframes r{to{transform:rotate(360deg)}}
@media (prefers-color-scheme:dark){html,body{background:#0b1220;color:#cbd5e1}.s{border-color:#334155;border-top-color:#2dd4bf}}
</style></head><body>` + body + `</body></html>`
}
