// Package peers turns a host name from the app into a tailnet IP address, using only the node's own list of peers.
//
// Why not let the Tailscale library resolve names itself? Its fallback for unknown names is the phone's normal DNS,
// which could turn a typo (or a hostile name) into a public address and send the connection out over the open
// internet. Resolving against the peer list only means a name either is one of your devices or it fails.
package peers

import (
	"errors"
	"net/netip"
	"strings"

	"forktailscale/internal/routing"
)

// Peer is the part of a tailnet device that name lookup needs.
type Peer struct {
	DNSName  string // full MagicDNS name, e.g. "homeserver.tail1234.ts.net." (may have a trailing dot)
	HostName string // the device's own host name, e.g. "homeserver"
	IPs      []netip.Addr
}

var (
	// ErrNotFound means no device on the tailnet has that name.
	ErrNotFound = errors.New("no device with that name on the tailnet")
	// ErrAmbiguous means two devices share that short name.
	ErrAmbiguous = errors.New("more than one device has that name; use its full .ts.net name or its IP")
	// ErrNotTailnet means the host is neither a tailnet IP nor a name.
	ErrNotTailnet = errors.New("not a tailnet address")
)

// Resolve returns the tailnet IP for host. IP literals must be tailnet addresses; names must match a peer's full
// MagicDNS name, its first DNS label, or its host name. IPv4 is preferred when a peer has both.
func Resolve(host string, all []Peer) (netip.Addr, error) {
	host = routing.Normalize(host)
	if addr, err := netip.ParseAddr(host); err == nil {
		addr = addr.Unmap()
		if !routing.IsTailnetIP(addr) {
			return netip.Addr{}, ErrNotTailnet
		}
		return addr, nil
	}
	if !routing.Allows(host) {
		return netip.Addr{}, ErrNotTailnet
	}

	// The full name or the first label of it is unique per tailnet; the host name is not guaranteed to be.
	var exact []Peer
	for _, p := range all {
		dns := routing.Normalize(p.DNSName)
		if dns == "" {
			continue
		}
		first := dns
		if i := strings.IndexByte(dns, '.'); i >= 0 {
			first = dns[:i]
		}
		if host == dns || host == first {
			exact = append(exact, p)
		}
	}
	if len(exact) == 1 {
		return pickIP(exact[0])
	}
	if len(exact) > 1 {
		return netip.Addr{}, ErrAmbiguous
	}

	var byHost []Peer
	for _, p := range all {
		if routing.Normalize(p.HostName) == host {
			byHost = append(byHost, p)
		}
	}
	switch len(byHost) {
	case 0:
		return netip.Addr{}, ErrNotFound
	case 1:
		return pickIP(byHost[0])
	default:
		return netip.Addr{}, ErrAmbiguous
	}
}

func pickIP(p Peer) (netip.Addr, error) {
	var v6 netip.Addr
	for _, ip := range p.IPs {
		ip = ip.Unmap()
		if !routing.IsTailnetIP(ip) {
			continue
		}
		if ip.Is4() {
			return ip, nil
		}
		if !v6.IsValid() {
			v6 = ip
		}
	}
	if v6.IsValid() {
		return v6, nil
	}
	return netip.Addr{}, ErrNotFound
}
