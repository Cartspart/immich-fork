// Package routing decides which hosts the app sends through the embedded Tailscale node.
//
// The rule is deliberately narrow: only addresses that can only exist on a tailnet. Everything else (public
// websites, LAN addresses, localhost) keeps using the normal network, so enabling Tailscale never changes how the
// rest of the app connects.
//
// The same rule exists in Dart (lib/fork/tailscale/logic/route_rule.dart) because Dart's HttpClient needs the answer
// synchronously. Both are tested against testdata/routing_cases.json, so they cannot drift apart unnoticed.
package routing

import (
	"net/netip"
	"strings"
)

var (
	// 100.64.0.0/10 is the CGNAT range Tailscale hands out IPv4 addresses from.
	tailnetV4 = netip.MustParsePrefix("100.64.0.0/10")
	// fd7a:115c:a1e0::/48 is Tailscale's IPv6 unique-local range.
	tailnetV6 = netip.MustParsePrefix("fd7a:115c:a1e0::/48")
)

// IsTailnetIP reports whether addr is in a range Tailscale assigns.
func IsTailnetIP(addr netip.Addr) bool {
	addr = addr.Unmap()
	return tailnetV4.Contains(addr) || tailnetV6.Contains(addr)
}

// Normalize lowercases a host and removes brackets, a zone, and a trailing dot. It returns "" for an empty host.
func Normalize(host string) string {
	host = strings.TrimSpace(strings.ToLower(host))
	host = strings.TrimPrefix(host, "[")
	host = strings.TrimSuffix(host, "]")
	if i := strings.IndexByte(host, '%'); i >= 0 {
		host = host[:i]
	}
	return strings.TrimSuffix(host, ".")
}

// Allows reports whether host (without a port) is a tailnet destination:
//   - a Tailscale IP address,
//   - a MagicDNS full name ending in ".ts.net",
//   - or a MagicDNS short name (a single label such as "homeserver").
func Allows(host string) bool {
	host = Normalize(host)
	if host == "" {
		return false
	}
	if addr, err := netip.ParseAddr(host); err == nil {
		return IsTailnetIP(addr)
	}
	if !validName(host) {
		return false
	}
	if strings.HasSuffix(host, ".ts.net") {
		return true
	}
	// A single label can only be a MagicDNS short name. "localhost" is excluded: it always means this phone.
	return !strings.Contains(host, ".") && host != "localhost"
}

func validName(name string) bool {
	if len(name) == 0 || len(name) > 253 {
		return false
	}
	for _, label := range strings.Split(name, ".") {
		if len(label) == 0 || len(label) > 63 {
			return false
		}
		for _, c := range label {
			ok := c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-' || c == '_'
			if !ok {
				return false
			}
		}
	}
	return true
}
