package control

import (
	"context"
	"fmt"
	"log/slog"
	"net/http"
	"strings"
	"time"
)

// Alert is a message for the developer's phone.
type Alert struct {
	Title    string
	Body     string
	Priority int    // 1 (min) to 5 (urgent), as ntfy defines them
	Tags     string // comma-separated ntfy tags; emoji shortcodes show as icons
}

// Notifier delivers alerts. Send must not block for long.
type Notifier interface {
	Send(ctx context.Context, a Alert) error
	// Describe says where alerts go, without secrets, for the console.
	Describe() string
}

// Ntfy posts alerts to an ntfy topic (https://ntfy.sh or a self-hosted
// server). Subscribe to the topic in the ntfy app on the phone to get push
// notifications; no account or Firebase project is needed.
type Ntfy struct {
	URL    string // e.g. https://ntfy.sh/dukaflow-alerts-<random>
	Token  string // optional access token for a protected topic
	client *http.Client
}

func NewNtfy(url, token string) *Ntfy {
	return &Ntfy{URL: url, Token: token, client: &http.Client{Timeout: 10 * time.Second}}
}

func (n *Ntfy) Send(ctx context.Context, a Alert) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, n.URL, strings.NewReader(a.Body))
	if err != nil {
		return err
	}
	req.Header.Set("Title", a.Title)
	if a.Priority > 0 {
		req.Header.Set("Priority", fmt.Sprint(a.Priority))
	}
	if a.Tags != "" {
		req.Header.Set("Tags", a.Tags)
	}
	if n.Token != "" {
		req.Header.Set("Authorization", "Bearer "+n.Token)
	}
	res, err := n.client.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode/100 != 2 {
		return fmt.Errorf("ntfy answered %s", res.Status)
	}
	return nil
}

// Describe shows the server and a masked topic: the topic name is the secret.
func (n *Ntfy) Describe() string {
	i := strings.LastIndex(n.URL, "/")
	if i < 0 || i == len(n.URL)-1 {
		return "ntfy"
	}
	topic := n.URL[i+1:]
	if len(topic) > 4 {
		topic = topic[:4] + strings.Repeat("•", 6)
	}
	return "ntfy · " + n.URL[:i+1] + topic
}

// LogNotifier only logs alerts; used when no channel is configured.
type LogNotifier struct{}

func (LogNotifier) Send(_ context.Context, a Alert) error {
	slog.Warn("alert (no notification channel configured)", "title", a.Title, "body", a.Body)
	return nil
}

func (LogNotifier) Describe() string { return "" }

// deliver sends an alert in the background, retrying a few times so a blip
// in the developer's own connection doesn't lose it.
func deliver(n Notifier, a Alert) {
	go func() {
		for attempt, wait := 1, 5*time.Second; attempt <= 4; attempt, wait = attempt+1, wait*3 {
			ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
			err := n.Send(ctx, a)
			cancel()
			if err == nil {
				return
			}
			slog.Warn("alert not delivered", "title", a.Title, "attempt", attempt, "err", err)
			time.Sleep(wait)
		}
	}()
}

// alertFor turns a status change into a phone notification.
func alertFor(t Transition) (Alert, bool) {
	switch {
	case t.To == StatusDown && t.Reason == "database_down":
		return Alert{
			Title: t.Name + " is down", Priority: 5, Tags: "rotating_light",
			Body: "The server is running but can't reach its database. Tills keep selling offline and will sync later.",
		}, true
	case t.To == StatusDown:
		return Alert{
			Title: t.Name + " is down", Priority: 5, Tags: "rotating_light",
			Body: fmt.Sprintf("No heartbeat since %s UTC. The server, its internet connection or the machine may be off.",
				t.Since.UTC().Format("15:04")),
		}, true
	case t.To == StatusUp && t.From == StatusDown:
		return Alert{
			Title: t.Name + " is back up", Priority: 3, Tags: "white_check_mark",
			Body: "Down for " + humanDuration(t.Down) + ".",
		}, true
	case t.To == StatusUp && t.From == StatusPending:
		return Alert{
			Title: t.Name + " connected", Priority: 2, Tags: "tada",
			Body: "First heartbeat received. It is now being monitored.",
		}, true
	}
	return Alert{}, false
}

func humanDuration(d time.Duration) string {
	switch {
	case d < time.Minute:
		return "under a minute"
	case d < time.Hour:
		m := int(d.Minutes())
		return fmt.Sprintf("%d minute%s", m, plural(m))
	case d < 48*time.Hour:
		h, m := int(d.Hours()), int(d.Minutes())%60
		if m == 0 {
			return fmt.Sprintf("%d hour%s", h, plural(h))
		}
		return fmt.Sprintf("%d h %d min", h, m)
	default:
		days := int(d.Hours() / 24)
		return fmt.Sprintf("%d days", days)
	}
}

func plural(n int) string {
	if n == 1 {
		return ""
	}
	return "s"
}
