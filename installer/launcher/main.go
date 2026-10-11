//go:build windows

// Command launcher opens one NK Flow app (POS or Inventory) in its own
// window. It is a real program with the app's icon, so the taskbar shows
// and pins NK Flow, not the browser. The page runs in WebView2, the Edge
// engine built into Windows; without WebView2 it falls back to an Edge app
// window.
//
// build-installer.ps1 builds it once per app, with that app's icon:
//
//	go build -ldflags "-H windowsgui -X main.appPath=pos" -o "NK Flow POS.exe"
package main

import (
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

// appPath is the app this launcher opens, set at build time.
var appPath = "pos"

var names = map[string]string{"pos": "NK Flow POS", "inventory": "NK Flow Inventory"}

// iconID is the icon resource mkres writes.
const iconID = 1

func main() {
	base := serverURL()
	url := base + appPath + "/"

	// One browser profile for both apps, kept per Windows user.
	data := filepath.Join(os.Getenv("LOCALAPPDATA"), "NKFlow", "WebView2")
	w := webview2.NewWithOptions(webview2.WebViewOptions{
		DataPath:  data,
		AutoFocus: true,
		WindowOptions: webview2.WindowOptions{
			Title:  names[appPath],
			Width:  1280,
			Height: 800,
			IconId: iconID,
			Center: true,
		},
	})
	if w == nil {
		openInEdge(url)
		return
	}
	defer w.Destroy()
	maximize(w.Window())

	w.SetHtml(waitingPage)
	go func() {
		waitForServer(base, 90*time.Second)
		w.Dispatch(func() { w.Navigate(url) })
	}()
	w.Run()
}

// serverURL is the shop server's address, which setup writes next to the
// launchers (the port can differ per shop); ends with a slash.
func serverURL() string {
	exe, err := os.Executable()
	if err == nil {
		if b, err := os.ReadFile(filepath.Join(filepath.Dir(exe), "server-url.txt")); err == nil {
			if s := strings.TrimSpace(string(b)); s != "" {
				return strings.TrimRight(s, "/") + "/"
			}
		}
	}
	return "http://localhost:8080/"
}

// waitForServer waits while the server starts (just after Windows starts,
// it may not be up yet), up to max.
func waitForServer(base string, max time.Duration) {
	client := http.Client{Timeout: 2 * time.Second}
	deadline := time.Now().Add(max)
	for time.Now().Before(deadline) {
		if res, err := client.Get(base + "healthz"); err == nil {
			res.Body.Close()
			if res.StatusCode == http.StatusOK {
				return
			}
		}
		time.Sleep(time.Second)
	}
}

func maximize(hwnd unsafe.Pointer) {
	const swMaximize = 3
	windows.NewLazySystemDLL("user32.dll").NewProc("ShowWindow").Call(uintptr(hwnd), swMaximize)
}

func openInEdge(url string) {
	for _, dir := range []string{os.Getenv("ProgramFiles(x86)"), os.Getenv("ProgramFiles")} {
		edge := filepath.Join(dir, `Microsoft\Edge\Application\msedge.exe`)
		if _, err := os.Stat(edge); err == nil {
			_ = exec.Command(edge, "--app="+url).Start()
			return
		}
	}
	_ = exec.Command("rundll32", "url.dll,FileProtocolHandler", url).Start()
}

const waitingPage = `<!doctype html><html><head><meta charset="utf-8"><style>
html,body{height:100%;margin:0;font-family:"Segoe UI",sans-serif;background:#f6f7f9;color:#334155}
body{display:flex;align-items:center;justify-content:center;flex-direction:column;gap:16px}
.s{width:36px;height:36px;border:4px solid #cbd5e1;border-top-color:#0f766e;border-radius:50%;animation:r 1s linear infinite}
@keyframes r{to{transform:rotate(360deg)}}
@media (prefers-color-scheme:dark){html,body{background:#0b1220;color:#cbd5e1}.s{border-color:#334155;border-top-color:#2dd4bf}}
</style></head><body><div class="s"></div><div>Starting NK Flow…</div></body></html>`
