// Package license defines NK Flow's plans and the entitlement a shop runs
// under. The control plane signs entitlements with Ed25519; a shop's API
// verifies and caches them, and works out its billing state from the dates
// itself, so plans and locks hold while the shop is offline.
package license

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"time"
)

// Plan is what a client pays for.
type Plan string

const (
	PlanBasic Plan = "basic"
	PlanPro   Plan = "pro"
	// PlanUnmanaged is a shop not connected to a control plane (development,
	// or a self-run install): everything is on and nothing locks.
	PlanUnmanaged Plan = "unmanaged"
)

func (p Plan) Valid() bool { return p == PlanBasic || p == PlanPro }

// Feature is something a plan may include.
type Feature string

const (
	// Charts on the manager dashboard; Basic gets tables.
	FeatureCharts Feature = "charts"
	// Low-stock notifications on the manager's phone; Basic shows them on the dashboard only.
	FeatureLowStockPush Feature = "low_stock_push"
	// Sales notifications on the owner's phone, grouped when the shop is busy.
	FeatureSalesPush Feature = "sales_push"
	// Employee and customer performance reports.
	FeatureStaffPerformance Feature = "staff_performance"
	// Fast and slow movers, time to sell out.
	FeatureProductInsights Feature = "product_insights"
	// Expiry dates on stock.
	FeatureExpiryTracking Feature = "expiry_tracking"
	// Kept copies of printed receipts for auditing.
	FeatureReceiptArchive Feature = "receipt_archive"
	// Selling on credit, and recording what customers pay off later.
	FeatureCreditSales Feature = "credit_sales"
	// The company details printed at the top of receipts.
	FeatureCompanyInfo Feature = "company_info"
	// Weekly and monthly reports, to read or download.
	FeaturePeriodReports Feature = "period_reports"
	// Clocking in and out, and hours worked per person.
	FeatureStaffHours Feature = "staff_hours"
	// Making barcodes for products without one, and printing barcode labels.
	FeatureBarcodeLabels Feature = "barcode_labels"
)

// FeatureInfo describes a feature for the console and the apps.
type FeatureInfo struct {
	Key   Feature `json:"key"`
	Label string  `json:"label"`
	About string  `json:"about"`
}

// Catalog lists every switchable feature in display order.
var Catalog = []FeatureInfo{
	{FeatureCharts, "Dashboard charts", "Sales, hourly and staff charts with drill-down. Without it the dashboard shows tables."},
	{FeatureLowStockPush, "Low-stock phone alerts", "Notifications on the manager's phone when stock runs low."},
	{FeatureSalesPush, "Sales phone alerts", "A notification on the owner's phone for each sale, grouped when the shop is busy, with the day's total."},
	{FeatureStaffPerformance, "Staff & customer performance", "How each employee and customer performs over time."},
	{FeatureProductInsights, "Product insights", "Fast and slow movers, and how long stock takes to sell out."},
	{FeatureExpiryTracking, "Expiry tracking", "Expiry dates on stock, with warnings before food expires."},
	{FeatureReceiptArchive, "Receipt archive", "Copies of every receipt kept for auditing."},
	{FeatureCreditSales, "Credit sales", "Sell on credit and record what customers pay off later: unpaid, partly paid, paid."},
	{FeatureCompanyInfo, "Company information", "The company's name, address, contacts and tax PIN printed at the top of receipts."},
	{FeaturePeriodReports, "Weekly & monthly reports", "Reports for any week or month, to read or download as PDF or CSV."},
	{FeatureStaffHours, "Worker hours", "Staff clock in and out; hours worked per person and per week."},
	{FeatureBarcodeLabels, "Barcode labels", "Make barcodes for products that have none, and print barcode labels on sticker sheets or a label printer."},
}

// Defaults are each plan's features and scanning-device limit.
func Defaults(p Plan) (map[Feature]bool, int) {
	on := p == PlanPro || p == PlanUnmanaged
	features := map[Feature]bool{}
	for _, f := range Catalog {
		features[f.Key] = on
	}
	switch p {
	case PlanPro:
		return features, 4
	case PlanUnmanaged:
		return features, 0 // no limit
	default:
		return features, 1
	}
}

// Entitlement is what the control plane grants one shop. It is signed as a
// whole; the shop never edits it.
type Entitlement struct {
	Version        int              `json:"v"`
	InstallationID string           `json:"installation_id"`
	ShopName       string           `json:"shop_name"`
	Plan           Plan             `json:"plan"`
	Features       map[Feature]bool `json:"features"`
	// MaxCaptureDevices is how many devices may scan barcodes and enter stock;
	// 0 means no limit.
	MaxCaptureDevices int `json:"max_capture_devices"`
	// PaidUntil is the last paid day (YYYY-MM-DD); empty means billing isn't enforced.
	PaidUntil string `json:"paid_until,omitempty"`
	GraceDays int    `json:"grace_days"`
	// Suspended locks the shop at once, whatever the dates.
	Suspended bool      `json:"suspended"`
	Support   string    `json:"support"`
	IssuedAt  time.Time `json:"issued_at"`
}

// Unmanaged is the entitlement of a shop without a control plane.
func Unmanaged() Entitlement {
	f, n := Defaults(PlanUnmanaged)
	return Entitlement{Version: 1, Plan: PlanUnmanaged, Features: f, MaxCaptureDevices: n}
}

// Pending is what a connected shop runs under before its first entitlement
// arrives: Basic features, not locked.
func Pending() Entitlement {
	f, n := Defaults(PlanBasic)
	return Entitlement{Version: 1, Plan: PlanBasic, Features: f, MaxCaptureDevices: n, GraceDays: 7}
}

// Billing is where a shop stands with its payments.
type Billing string

const (
	BillingActive    Billing = "active"
	BillingGrace     Billing = "grace"     // past due, still working
	BillingLocked    Billing = "locked"    // grace over: dashboard and POS locked
	BillingSuspended Billing = "suspended" // locked by the developer
	// BillingNotActivated: a shop connected to a control plane that hasn't
	// been activated with a sign-up code yet.
	BillingNotActivated Billing = "not_activated"
	// BillingOffline: the shop's server hasn't reached the control plane for
	// MaxOffline, so its licence can't be renewed.
	BillingOffline Billing = "offline"
)

// State is an entitlement evaluated at a moment.
type State struct {
	Entitlement
	Billing Billing `json:"billing"`
	// DaysLeft until the lock: days of paid time while active, of grace while
	// in grace; null when billing isn't enforced.
	DaysLeft  *int   `json:"days_left"`
	LocksOn   string `json:"locks_on,omitempty"` // first locked day
	Locked    bool   `json:"locked"`
	Managed   bool   `json:"managed"`
	Verified  bool   `json:"verified"` // signed by the control plane
	CheckedAt string `json:"checked_at"`
}

// MaxOffline is how long a shop keeps working without reaching the control
// plane. Every heartbeat renews it; a shop that blocks the control plane to
// dodge a suspension locks when it runs out.
const MaxOffline = 30 * 24 * time.Hour

// Has reports whether a feature is on.
func (e Entitlement) Has(f Feature) bool { return e.Features[f] }

// Evaluate works out the billing state on the shop's day `today`
// (YYYY-MM-DD in the shop's time zone).
func (e Entitlement) Evaluate(now time.Time, loc *time.Location) State {
	s := State{Entitlement: e, Billing: BillingActive, Managed: e.Plan != PlanUnmanaged, CheckedAt: now.UTC().Format(time.RFC3339)}
	if e.Suspended {
		s.Billing, s.Locked = BillingSuspended, true
		return s
	}
	if s.Managed && !e.IssuedAt.IsZero() && now.Sub(e.IssuedAt) > MaxOffline {
		s.Billing, s.Locked = BillingOffline, true
		return s
	}
	if e.PaidUntil == "" {
		return s
	}
	paid, err := time.ParseInLocation("2006-01-02", e.PaidUntil, loc)
	if err != nil {
		return s
	}
	today := now.In(loc)
	today = time.Date(today.Year(), today.Month(), today.Day(), 0, 0, 0, 0, loc)
	lockDay := paid.AddDate(0, 0, max(e.GraceDays, 0)+1)
	s.LocksOn = lockDay.Format("2006-01-02")
	days := func(a, b time.Time) int { return int(b.Sub(a).Hours()/24 + 0.5) }
	switch {
	case !today.After(paid):
		n := days(today, paid)
		s.DaysLeft = &n
	case today.Before(lockDay):
		s.Billing = BillingGrace
		n := days(today, lockDay)
		s.DaysLeft = &n
	default:
		s.Billing, s.Locked = BillingLocked, true
		zero := 0
		s.DaysLeft = &zero
	}
	return s
}

// Signed is an entitlement with the control plane's signature, as it travels
// and as the shop stores it.
type Signed struct {
	Payload   string `json:"payload"`   // base64 of the entitlement JSON
	Signature string `json:"signature"` // base64 Ed25519 signature of the decoded payload
}

// Sign signs an entitlement.
func Sign(e Entitlement, key ed25519.PrivateKey) (Signed, error) {
	body, err := json.Marshal(e)
	if err != nil {
		return Signed{}, err
	}
	return Signed{
		Payload:   base64.StdEncoding.EncodeToString(body),
		Signature: base64.StdEncoding.EncodeToString(ed25519.Sign(key, body)),
	}, nil
}

var ErrBadSignature = errors.New("entitlement signature doesn't match")

// Verify checks the signature and returns the entitlement.
func (s Signed) Verify(pub ed25519.PublicKey) (Entitlement, error) {
	var e Entitlement
	body, err := base64.StdEncoding.DecodeString(s.Payload)
	if err != nil {
		return e, fmt.Errorf("entitlement payload: %w", err)
	}
	sig, err := base64.StdEncoding.DecodeString(s.Signature)
	if err != nil || !ed25519.Verify(pub, body, sig) {
		return e, ErrBadSignature
	}
	if err := json.Unmarshal(body, &e); err != nil {
		return e, fmt.Errorf("entitlement body: %w", err)
	}
	return e, nil
}

// ParsePublicKey reads a base64 Ed25519 public key, as the console shows it.
func ParsePublicKey(s string) (ed25519.PublicKey, error) {
	b, err := base64.StdEncoding.DecodeString(s)
	if err != nil || len(b) != ed25519.PublicKeySize {
		return nil, errors.New("CONTROL_PUBLIC_KEY must be the base64 public key shown in the console")
	}
	return ed25519.PublicKey(b), nil
}
