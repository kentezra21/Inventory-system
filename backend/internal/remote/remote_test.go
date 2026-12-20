package remote

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

// fakeCloudflared stands in for cloudflared: each run writes its arguments
// and TUNNEL_TOKEN to a file named after its process, then waits to be
// stopped, or quits at once when the token is "crash".
const fakeCloudflared = `package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
)

func main() {
	token := os.Getenv("TUNNEL_TOKEN")
	_ = os.WriteFile(filepath.Join(os.Getenv("FAKE_OUT"), fmt.Sprint(os.Getpid())),
		[]byte(strings.Join(os.Args[1:], " ")+"|"+token), 0o644)
	fmt.Println("2026-12-20T10:00:00Z INF Registered tunnel connection connIndex=0")
	if token == "crash" {
		os.Exit(1)
	}
	time.Sleep(time.Hour)
}
`

func TestTunnelRunsCloudflaredWithTheToken(t *testing.T) {
	dir := t.TempDir()
	src := filepath.Join(dir, "main.go")
	if err := os.WriteFile(src, []byte(fakeCloudflared), 0o644); err != nil {
		t.Fatal(err)
	}
	exe := filepath.Join(dir, "cloudflared")
	if runtime.GOOS == "windows" {
		exe += ".exe"
	}
	if out, err := exec.Command("go", "build", "-o", exe, src).CombinedOutput(); err != nil {
		t.Fatalf("building the fake: %v\n%s", err, out)
	}
	runs := filepath.Join(dir, "runs")
	_ = os.Mkdir(runs, 0o755)
	t.Setenv("FAKE_OUT", runs)

	started := func() []string {
		entries, _ := os.ReadDir(runs)
		var out []string
		for _, e := range entries {
			b, _ := os.ReadFile(filepath.Join(runs, e.Name()))
			out = append(out, string(b))
		}
		return out
	}
	waitRuns := func(n int) []string {
		t.Helper()
		// Generous: antivirus scans a freshly built program on its first run.
		deadline := time.Now().Add(60 * time.Second)
		for {
			if r := started(); len(r) >= n {
				return r
			}
			if time.Now().After(deadline) {
				t.Fatalf("cloudflared started %d times, want %d", len(started()), n)
			}
			time.Sleep(20 * time.Millisecond)
		}
	}

	tun := New(exe)
	tun.Backoff = 50 * time.Millisecond
	t.Cleanup(tun.Stop)
	tun.Set("https://duka.example.com", "token-1")
	if r := waitRuns(1); r[0] != "tunnel --no-autoupdate run|token-1" {
		t.Fatalf("ran %q: want the token in the environment, not the arguments", r[0])
	}
	if tun.URL() != "https://duka.example.com" {
		t.Fatalf("url %q", tun.URL())
	}

	// Every heartbeat sends the same token: nothing restarts.
	tun.Set("https://duka.example.com", "token-1")
	time.Sleep(300 * time.Millisecond)
	if n := len(started()); n != 1 {
		t.Fatalf("restarted on the same token: %d runs", n)
	}

	// A new token (the shop was activated again) replaces it.
	tun.Set("https://duka.example.com", "token-2")
	if r := waitRuns(2); !strings.Contains(strings.Join(r, ","), "|token-2") {
		t.Fatalf("runs %v", r)
	}

	// If it stops, it's started again.
	tun.Set("https://duka.example.com", "crash")
	waitRuns(5)

	tun.Stop()
	if tun.URL() != "" {
		t.Fatal("still has an address after Stop")
	}
	n := len(started())
	time.Sleep(300 * time.Millisecond)
	if len(started()) != n {
		t.Fatal("cloudflared started again after Stop")
	}
}
