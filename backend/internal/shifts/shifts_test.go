package shifts

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/db"
)

// Integration test: runs only when TEST_DATABASE_URL points at a disposable
// database.
func TestClockInAndOut(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	if err := db.Migrate(url); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	pool, err := db.Connect(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	s := NewStore(pool)
	newUser := func(name string) uuid.UUID {
		var id uuid.UUID
		if err := pool.QueryRow(ctx, `INSERT INTO users (email, name, password_hash, role)
			VALUES ($1, $2, 'x', 'cashier') RETURNING id`, uuid.NewString()+"@test.local", name).Scan(&id); err != nil {
			t.Fatal(err)
		}
		return id
	}
	worker, manager := newUser("Shift Worker"), newUser("Shift Manager")
	t0 := time.Now().Add(-10 * time.Hour).Truncate(time.Second)

	if _, err := s.ClockOut(ctx, worker, t0); !errors.Is(err, ErrNotIn) {
		t.Fatalf("clock out before in: %v", err)
	}
	in, err := s.ClockIn(ctx, worker, t0)
	if err != nil || in.EndedAt != nil {
		t.Fatalf("clock in: %+v %v", in, err)
	}
	if _, err := s.ClockIn(ctx, worker, t0.Add(time.Minute)); !errors.Is(err, ErrAlreadyIn) {
		t.Fatalf("second clock in: %v", err)
	}
	out, err := s.ClockOut(ctx, worker, t0.Add(4*time.Hour))
	if err != nil || out.Seconds != 4*3600 {
		t.Fatalf("clock out: %+v %v", out, err)
	}

	// A forgotten shift, closed by a manager.
	open, err := s.ClockIn(ctx, worker, t0.Add(5*time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	if cur, _ := s.Current(ctx, worker, t0.Add(6*time.Hour)); cur == nil || cur.ID != open.ID {
		t.Fatalf("current: %+v", cur)
	}
	ended, err := s.End(ctx, open.ID, manager, t0.Add(7*time.Hour), time.Now())
	if err != nil || ended.EndedBy != "Shift Manager" || ended.Seconds != 2*3600 {
		t.Fatalf("manager ends shift: %+v %v", ended, err)
	}

	// The report counts only the part inside the period.
	rep, err := s.Report(ctx, t0.Add(time.Hour), t0.Add(24*time.Hour), time.Now())
	if err != nil {
		t.Fatal(err)
	}
	var mine *Person
	for i := range rep.People {
		if rep.People[i].UserID == worker {
			mine = &rep.People[i]
		}
	}
	if mine == nil || mine.Seconds != 5*3600 || mine.Shifts != 2 || mine.OnShift {
		t.Fatalf("report: %+v", rep.People)
	}
}
