package products

import (
	"slices"
	"testing"
)

func TestNormalizeBarcode(t *testing.T) {
	cases := []struct {
		in      string
		want    string
		wantErr bool
	}{
		{"5901234123457", "5901234123457", false},
		{"  5901234123457\r\n", "5901234123457", false}, // keyboard-wedge scanners append CR/LF
		{"\t", "", true},
		{"ABC 123", "", true},
		{string(make([]byte, 65)), "", true},
	}
	for _, c := range cases {
		got, err := NormalizeBarcode(c.in)
		if (err != nil) != c.wantErr || got != c.want {
			t.Errorf("NormalizeBarcode(%q) = %q, %v", c.in, got, err)
		}
	}
}

func TestCreateInputNormalize(t *testing.T) {
	in := CreateInput{SKU: " SKU-1 ", Name: " Milk ", PriceCents: 120, Barcodes: []string{"111", " 111 ", "222"}}
	if err := in.Normalize(); err != nil {
		t.Fatal(err)
	}
	if in.SKU != "SKU-1" || in.Name != "Milk" {
		t.Fatalf("not trimmed: %+v", in)
	}
	if !slices.Equal(in.Barcodes, []string{"111", "222"}) {
		t.Fatalf("barcodes not deduped: %v", in.Barcodes)
	}
	if in.TrackStock == nil || !*in.TrackStock {
		t.Fatal("track_stock should default to true")
	}

	bad := []CreateInput{
		{Name: "x", PriceCents: 1},
		{SKU: "x", PriceCents: 1},
		{SKU: "x", Name: "x", PriceCents: -1},
		{SKU: "x", Name: "x", TaxRateBP: 10001},
	}
	for _, b := range bad {
		if err := b.Normalize(); err == nil {
			t.Errorf("expected error for %+v", b)
		}
	}
}

func TestUpdateInputNormalize(t *testing.T) {
	empty := "  "
	if err := (&UpdateInput{Name: &empty}).Normalize(); err == nil {
		t.Fatal("blank name accepted")
	}
	neg := int64(-5)
	if err := (&UpdateInput{PriceCents: &neg}).Normalize(); err == nil {
		t.Fatal("negative price accepted")
	}
}

func TestUnits(t *testing.T) {
	in := CreateInput{SKU: "CAB-1", Name: "Copper cable", PriceCents: 8500}
	if err := in.Normalize(); err != nil || in.Unit != "pcs" {
		t.Fatalf("no unit: %q %v, want pcs", in.Unit, err)
	}
	in.Unit = " M "
	if err := in.Normalize(); err != nil || in.Unit != "m" {
		t.Fatalf("unit %q %v, want m", in.Unit, err)
	}
	in.Unit = "inch"
	if err := in.Normalize(); err == nil {
		t.Fatal("an unknown unit was accepted")
	}
	bad, cm := "yard", "CM"
	if err := (&UpdateInput{Unit: &bad}).Normalize(); err == nil {
		t.Fatal("an update to an unknown unit was accepted")
	}
	up := UpdateInput{Unit: &cm}
	if err := up.Normalize(); err != nil || *up.Unit != "cm" {
		t.Fatalf("update unit %q %v", *up.Unit, err)
	}
}
