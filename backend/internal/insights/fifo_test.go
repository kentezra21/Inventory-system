package insights

import (
	"testing"
	"time"
)

func TestFIFOSellsTheOldestDeliveryFirst(t *testing.T) {
	day := func(n int) time.Time { return time.Date(2026, 10, n, 9, 0, 0, 0, time.UTC) }
	exp := day(30)
	got := FIFO(4, day(1), []Move{
		{At: day(2), Delta: 10, Receive: true, Expiry: &exp}, // delivery A
		{At: day(3), Delta: -6},                              // 4 opening + 2 of A
		{At: day(5), Delta: 5, Receive: true},                // delivery B
		{At: day(7), Delta: -8},                              // A's last 8 → A sold out on the 7th
		{At: day(8), Delta: 1},                               // a count finds one more: tops up B
		{At: day(9), Delta: -2},                              // 2 of B
	})
	if len(got) != 3 {
		t.Fatalf("deliveries: %+v", got)
	}
	opening, a, b := got[0], got[1], got[2]
	if !opening.Opening || opening.Remaining != 0 || !opening.SoldOutAt.Equal(day(3)) {
		t.Errorf("opening: %+v", opening)
	}
	if a.Remaining != 0 || !a.SoldOutAt.Equal(day(7)) || a.Expiry == nil || daysBetween(a.ReceivedAt, *a.SoldOutAt) != 5 {
		t.Errorf("delivery A: %+v", a)
	}
	if b.Qty != 6 || b.Remaining != 4 || b.SoldOutAt != nil || b.Sold() != 2 {
		t.Errorf("delivery B: %+v", b)
	}
}

func TestFIFORepaysNegativeStockFromTheNextDelivery(t *testing.T) {
	day := func(n int) time.Time { return time.Date(2026, 10, n, 9, 0, 0, 0, time.UTC) }
	got := FIFO(0, day(1), []Move{
		{At: day(2), Delta: -3},                // oversold: 3 short
		{At: day(3), Delta: 10, Receive: true}, // 3 of it cover the shortfall
		{At: day(4), Delta: -7},
	})
	if len(got) != 1 || got[0].Remaining != 0 || !got[0].SoldOutAt.Equal(day(4)) {
		t.Fatalf("got %+v", got)
	}
}
