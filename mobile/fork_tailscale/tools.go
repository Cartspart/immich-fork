//go:build tools

// Package tools pins the gomobile version in go.mod (go.sum holds its checksum), so CI builds with exactly the
// version that was reviewed.
package tools

import _ "golang.org/x/mobile/bind"
