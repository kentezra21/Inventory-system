// Package remote runs cloudflared on the shop's PC. It connects the shop's
// server out to Cloudflare, so the shop's apps open at its remote address
// (https://<shop>.<domain>) away from its Wi-Fi: the owner and managers on
// their own Wi-Fi or mobile data. The control plane makes the tunnel and
// sends its token in heartbeat replies. Nothing at the shop listens on the
// internet, and no port is opened on its router.
package remote

import (
	"bufio"
	"context"
	"io"
	"log/slog"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

// Find is cloudflared's path: CLOUDFLARED_PATH, or cloudflared\cloudflared.exe
// next to the server's folder, as the Windows installer puts it. Empty when
// it isn't installed: the shop then has no remote address.
func Find() string {
	if p := strings.TrimSpace(os.Getenv("CLOUDFLARED_PATH")); p != "" {
		if _, err := os.Stat(p); err == nil {
			return p
		}
		return ""
	}
	exe, err := os.Executable()
	if err != nil {
		return ""
	}
	name := "cloudflared"
	if runtime.GOOS == "windows" {
		name += ".exe"
	}
	p := filepath.Join(filepath.Dir(exe), "..", "cloudflared", name)
	if _, err := os.Stat(p); err != nil {
		return ""
	}
	return p
}

// Tunnel keeps one cloudflared running with the shop's current token.
type Tunnel struct {
	path string
	// Backoff is the first wait before restarting cloudflared after it
	// stops; it doubles each time, up to two minutes.
	Backoff time.Duration

	mu     sync.Mutex
	url    string
	token  string
	cancel context.CancelFunc
	done   chan struct{}
}

func New(path string) *Tunnel { return &Tunnel{path: path, Backoff: 5 * time.Second} }

// URL is the shop's remote address once the control plane has sent it.
func (t *Tunnel) URL() string {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.url
}

// Set runs cloudflared with token, replacing one running with another. The
// same token again changes nothing.
func (t *Tunnel) Set(url, token string) {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.url = url
	if token == t.token {
		return
	}
	t.stopLocked()
	t.token = token
	if token == "" {
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	t.cancel, t.done = cancel, make(chan struct{})
	slog.Info("remote address on", "url", url)
	go t.run(ctx, token, t.done)
}

// Stop ends cloudflared and forgets the address: the shop moved to another
// PC, was removed, or the server is stopping.
func (t *Tunnel) Stop() {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.stopLocked()
	t.url, t.token = "", ""
}

func (t *Tunnel) stopLocked() {
	if t.cancel != nil {
		t.cancel()
		<-t.done
		t.cancel, t.done = nil, nil
	}
}

// run starts cloudflared and starts it again when it stops, until ctx ends.
func (t *Tunnel) run(ctx context.Context, token string, done chan struct{}) {
	defer close(done)
	wait := t.Backoff
	for ctx.Err() == nil {
		started := time.Now()
		cmd := exec.CommandContext(ctx, t.path, "tunnel", "--no-autoupdate", "run")
		// The token goes in the environment, not the command line, which
		// other programs on the PC can read.
		cmd.Env = append(os.Environ(), "TUNNEL_TOKEN="+token)
		out, err := cmd.StdoutPipe()
		if err == nil {
			cmd.Stderr = cmd.Stdout
			err = cmd.Start()
		}
		if err == nil {
			logLines(out)
			err = cmd.Wait()
		}
		if ctx.Err() != nil {
			return
		}
		slog.Warn("cloudflared stopped", "err", err)
		if time.Since(started) > 5*time.Minute {
			wait = t.Backoff // it had been running fine
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(wait):
		}
		wait = min(wait*2, 2*time.Minute)
	}
}

// logLines passes cloudflared's errors and its connection news to the
// server's log; the rest is noise.
func logLines(r io.Reader) {
	sc := bufio.NewScanner(r)
	for sc.Scan() {
		line := sc.Text()
		switch {
		case strings.Contains(line, " ERR "):
			slog.Warn("cloudflared", "line", line)
		case strings.Contains(line, "Registered tunnel connection"):
			slog.Info("cloudflared", "line", line)
		}
	}
}
