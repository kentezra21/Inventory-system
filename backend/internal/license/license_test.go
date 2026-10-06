package license

import (
	"crypto/ed25519"
	"testing"
	"time"
)

func TestBillingStates(t *testing.T) {
	loc := time.FixedZone("EAT", 3*3600)
	e := Pending()
	e.PaidUntil = "2026-11-05"
	e.GraceDays = 7
	at := func(day string) State {
		d, _ := time.ParseInLocation("2006-01-02 15:04", day+" 10:00", loc)
		return e.Evaluate(d, loc)
	}
	cases := []struct {
		day    string
		want   Billing
		left   int
		locked bool
	}{
		{"2026-11-01", BillingActive, 4, false},
		{"2026-11-05", BillingActive, 0, false}, // the last paid day still works
		{"2026-11-06", BillingGrace, 7, false},  // grace: 6th..12th
		{"2026-11-12", BillingGrace, 1, false},
		{"2026-11-13", BillingLocked, 0, true},
		{"2027-01-01", BillingLocked, 0, true},
	}
	for _, c := range cases {
		s := at(c.day)
		if s.Billing != c.want || *s.DaysLeft != c.left || s.Locked != c.locked || s.LocksOn != "2026-11-13" {
			t.Errorf("%s: got %s, %d left, locked %v, locks on %s", c.day, s.Billing, *s.DaysLeft, s.Locked, s.LocksOn)
		}
	}

	e.Suspended = true
	if s := at("2026-11-01"); s.Billing != BillingSuspended || !s.Locked {
		t.Errorf("suspended: %+v", s)
	}
	e.Suspended, e.PaidUntil = false, ""
	if s := at("2030-01-01"); s.Billing != BillingActive || s.DaysLeft != nil {
		t.Errorf("no billing: %+v", s)
	}
}

func TestPlanDefaults(t *testing.T) {
	basic, n := Defaults(PlanBasic)
	if n != 1 || basic[FeatureCharts] || basic[FeatureLowStockPush] {
		t.Errorf("basic: %v %d", basic, n)
	}
	pro, n := Defaults(PlanPro)
	if n != 4 || !pro[FeatureCharts] || !pro[FeatureReceiptArchive] || len(pro) != len(Catalog) {
		t.Errorf("pro: %v %d", pro, n)
	}
	if u := Unmanaged(); u.MaxCaptureDevices != 0 || !u.Has(FeatureCharts) || u.Evaluate(time.Now(), time.UTC).Managed {
		t.Errorf("unmanaged: %+v", u)
	}
}

func TestSignatureRejectsTampering(t *testing.T) {
	pub, priv, _ := ed25519.GenerateKey(nil)
	e := Pending()
	e.InstallationID = "shop-1"
	signed, err := Sign(e, priv)
	if err != nil {
		t.Fatal(err)
	}
	got, err := signed.Verify(pub)
	if err != nil || got.InstallationID != "shop-1" || got.Plan != PlanBasic {
		t.Fatalf("verify: %+v %v", got, err)
	}

	// Upgrading yourself to Pro by editing the stored payload fails.
	e.Plan = PlanPro
	forged, _ := Sign(e, priv)
	forged.Signature = signed.Signature
	if _, err := forged.Verify(pub); err != ErrBadSignature {
		t.Fatalf("forged payload accepted: %v", err)
	}
	otherPub, _, _ := ed25519.GenerateKey(nil)
	if _, err := signed.Verify(otherPub); err != ErrBadSignature {
		t.Fatalf("wrong key accepted: %v", err)
	}
	if _, err := ParsePublicKey("not-a-key"); err == nil {
		t.Fatal("bad public key accepted")
	}
}
