// Package insights is the Pro reporting: staff and customer performance,
// fast and slow products, how long deliveries take to sell, and stock that
// is about to expire.
package insights

import (
	"math"
	"time"
)

// Move is one stock movement of one product, oldest first.
type Move struct {
	At      time.Time
	Delta   float64
	Receive bool
	Expiry  *time.Time // receive movements only
}

// Delivery is stock that arrived together and how it has sold since.
type Delivery struct {
	ReceivedAt time.Time  `json:"received_at"`
	Qty        float64    `json:"qty"`
	Remaining  float64    `json:"remaining"`
	Expiry     *time.Time `json:"expiry_date"`
	SoldOutAt  *time.Time `json:"sold_out_at"`
	// Opening is stock that was already there when the history starts.
	Opening bool `json:"opening"`
}

// Sold is how much of the delivery has gone.
func (d Delivery) Sold() float64 { return round3(d.Qty - d.Remaining) }

// FIFO replays a product's movements assuming the oldest stock leaves first,
// which is how shelves are worked. Receipts start a delivery; sales and
// downward adjustments use up the oldest delivery first; upward corrections
// top up the newest one. Stock that went below zero is repaid by the next
// delivery before it counts as on the shelf.
func FIFO(opening float64, openingAt time.Time, moves []Move) []Delivery {
	var out []Delivery
	if opening > 0 {
		out = append(out, Delivery{ReceivedAt: openingAt, Qty: opening, Remaining: opening, Opening: true})
	}
	debt := 0.0
	if opening < 0 {
		debt = -opening
	}
	first := 0 // oldest delivery that still has stock
	for _, m := range moves {
		switch {
		case m.Receive && m.Delta > 0:
			d := Delivery{ReceivedAt: m.At, Qty: m.Delta, Remaining: m.Delta, Expiry: m.Expiry}
			if debt > 0 {
				repay := math.Min(debt, d.Remaining)
				d.Remaining = round3(d.Remaining - repay)
				debt = round3(debt - repay)
				if d.Remaining == 0 {
					at := m.At
					d.SoldOutAt = &at
				}
			}
			out = append(out, d)
		case m.Delta > 0:
			if len(out) == 0 {
				out = append(out, Delivery{ReceivedAt: m.At, Qty: m.Delta, Remaining: m.Delta, Opening: true})
				continue
			}
			last := &out[len(out)-1]
			last.Qty = round3(last.Qty + m.Delta)
			last.Remaining = round3(last.Remaining + m.Delta)
			last.SoldOutAt = nil
			if first > len(out)-1 {
				first = len(out) - 1
			}
		case m.Delta < 0:
			need := -m.Delta
			for need > 0 && first < len(out) {
				d := &out[first]
				take := math.Min(need, d.Remaining)
				d.Remaining = round3(d.Remaining - take)
				need = round3(need - take)
				if d.Remaining == 0 {
					if d.SoldOutAt == nil {
						at := m.At
						d.SoldOutAt = &at
					}
					first++
				}
			}
			debt = round3(debt + need)
		}
		// Skip deliveries emptied by debt repayment.
		for first < len(out) && out[first].Remaining == 0 {
			first++
		}
	}
	return out
}

func round3(v float64) float64 { return math.Round(v*1000) / 1000 }

// daysBetween is a duration in days, to one decimal.
func daysBetween(a, b time.Time) float64 {
	return math.Round(b.Sub(a).Hours()/24*10) / 10
}
