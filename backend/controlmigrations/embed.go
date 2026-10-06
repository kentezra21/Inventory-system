// Package controlmigrations embeds the control plane's SQL migrations. They
// run against the control plane's own database, never a shop's.
package controlmigrations

import "embed"

//go:embed *.sql
var FS embed.FS
