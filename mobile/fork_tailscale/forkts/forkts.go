// Package forkts embeds a Tailscale node (tailscale.com/tsnet) in the Android app, so the app can reach the home
// server over a tailnet without Android's system VPN slot (which another VPN app may already hold).
//
// It is compiled into an Android library with gomobile (see mobile/fork_tailscale/README.md); only simple types
// cross that boundary, which is why the API speaks strings, JSON and an interface the Kotlin side implements.
//
// Security properties, in one place:
//   - The node's secret keys are stored only encrypted, with a key from the Android Keystore (Sealer).
//   - Nothing is uploaded to Tailscale except what the node needs to work (control-plane and relay traffic): the log
//     uploader is switched off at runtime and, in the shipped build, compiled out (build tag ts_omit_logtail).
//   - The proxy that the app's HTTP clients use is loopback-only, password-protected and limited to tailnet hosts
//     (internal/authproxy), and names are resolved against your own peer list only (internal/peers).
//   - The auth key, if one is used, is held in memory for the first sign-in and never written anywhere by this code.
package forkts

import (
	"fmt"

	// Opt in to Android support for tsnet: finds the network interfaces Android hides from apps, and DNS.
	_ "tailscale.com/feature/androidbin"

	"forktailscale/internal/routing"
)

// Sealer encrypts and authenticates the node's stored secrets. The Android implementation uses an AES-GCM key held
// by the Android Keystore. aad (the storage slot name) is bound to the ciphertext.
type Sealer interface {
	Seal(plain []byte, aad string) ([]byte, error)
	Open(sealed []byte, aad string) ([]byte, error)
}

// RouteAllowed reports whether host is a tailnet destination that should go through the node (a Tailscale IP, a
// ".ts.net" name or a single-label MagicDNS name). The Kotlin proxy selector asks this for every request.
func RouteAllowed(host string) bool { return routing.Allows(host) }

// recoverToError turns a panic in Go into an error instead of crashing the whole app.
func recoverToError(err *error) {
	if r := recover(); r != nil {
		// The panic value only: a stack trace could carry addresses.
		*err = fmt.Errorf("internal error: %v", r)
	}
}
