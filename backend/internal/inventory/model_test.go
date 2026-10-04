package inventory

import (
	"strings"
	"testing"

	"github.com/google/uuid"
)

func f(v float64) *float64 { return &v }

func TestBatchNormalize(t *testing.T) {
	a, b := uuid.New(), uuid.New()
	tests := []struct {
		name    string
		in      BatchInput
		wantErr string
	}{
		{"receive ok", BatchInput{Type: "receive", Items: []ItemInput{{ProductID: a, Quantity: f(3)}, {ProductID: b, Quantity: f(0.25)}}}, ""},
		{"adjust delta ok", BatchInput{Type: "adjust", Items: []ItemInput{{ProductID: a, Delta: f(-2)}}}, ""},
		{"adjust count ok", BatchInput{Type: "adjust", Items: []ItemInput{{ProductID: a, Counted: f(0)}}}, ""},
		{"bad type", BatchInput{Type: "sale", Items: []ItemInput{{ProductID: a, Quantity: f(1)}}}, "type must be"},
		{"no items", BatchInput{Type: "receive"}, "between 1 and 200"},
		{"missing product", BatchInput{Type: "receive", Items: []ItemInput{{Quantity: f(1)}}}, "product_id"},
		{"duplicate product", BatchInput{Type: "receive", Items: []ItemInput{{ProductID: a, Quantity: f(1)}, {ProductID: a, Quantity: f(1)}}}, "only once"},
		{"receive zero", BatchInput{Type: "receive", Items: []ItemInput{{ProductID: a, Quantity: f(0)}}}, "greater than 0"},
		{"receive with delta", BatchInput{Type: "receive", Items: []ItemInput{{ProductID: a, Delta: f(1)}}}, "take quantity"},
		{"adjust with both", BatchInput{Type: "adjust", Items: []ItemInput{{ProductID: a, Delta: f(1), Counted: f(2)}}}, "exactly one"},
		{"adjust with neither", BatchInput{Type: "adjust", Items: []ItemInput{{ProductID: a}}}, "exactly one"},
		{"adjust zero delta", BatchInput{Type: "adjust", Items: []ItemInput{{ProductID: a, Delta: f(0.0001)}}}, "cannot be 0"},
		{"negative count", BatchInput{Type: "adjust", Items: []ItemInput{{ProductID: a, Counted: f(-1)}}}, "negative"},
		{"huge", BatchInput{Type: "receive", Items: []ItemInput{{ProductID: a, Quantity: f(2e9)}}}, "between"},
		{"long note", BatchInput{Type: "receive", Note: strings.Repeat("x", 501), Items: []ItemInput{{ProductID: a, Quantity: f(1)}}}, "too long"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			err := tt.in.Normalize()
			if tt.wantErr == "" {
				if err != nil {
					t.Fatalf("unexpected error: %v", err)
				}
				return
			}
			if err == nil || !strings.Contains(err.Error(), tt.wantErr) {
				t.Fatalf("got %v, want error containing %q", err, tt.wantErr)
			}
		})
	}
}

func TestQuantitiesRoundToThreeDecimals(t *testing.T) {
	in := BatchInput{Type: "receive", Items: []ItemInput{{ProductID: uuid.New(), Quantity: f(1.23456)}}}
	if err := in.Normalize(); err != nil {
		t.Fatal(err)
	}
	if got := *in.Items[0].Quantity; got != 1.235 {
		t.Fatalf("got %v, want 1.235", got)
	}
}
