package peers

import (
	"errors"
	"net/netip"
	"testing"
)

func ip(s string) netip.Addr { return netip.MustParseAddr(s) }

var tailnet = []Peer{
	{DNSName: "homeserver.tail1234.ts.net.", HostName: "homeserver", IPs: []netip.Addr{ip("fd7a:115c:a1e0::1"), ip("100.64.0.5")}},
	{DNSName: "laptop.tail1234.ts.net.", HostName: "Laptop", IPs: []netip.Addr{ip("100.64.0.6")}},
	{DNSName: "nas.tail1234.ts.net.", HostName: "nas", IPs: []netip.Addr{ip("100.64.0.7")}},
	{DNSName: "nas-1.tail1234.ts.net.", HostName: "nas", IPs: []netip.Addr{ip("100.64.0.8")}}, // same host name, different DNS name
	{DNSName: "", HostName: "ghost", IPs: []netip.Addr{ip("100.64.0.9")}},
}

func TestResolve(t *testing.T) {
	cases := []struct {
		host string
		want string
		err  error
	}{
		{"homeserver", "100.64.0.5", nil}, // IPv4 preferred
		{"HomeServer.", "100.64.0.5", nil},
		{"homeserver.tail1234.ts.net", "100.64.0.5", nil},
		{"laptop", "100.64.0.6", nil}, // matches the DNS label although HostName is capitalised
		{"nas", "100.64.0.7", nil},    // the DNS label is unique even when host names collide
		{"nas-1", "100.64.0.8", nil},
		{"ghost", "100.64.0.9", nil}, // only a host name to go on
		{"100.64.0.77", "100.64.0.77", nil},
		{"::ffff:100.64.0.5", "100.64.0.5", nil},
		{"unknown", "", ErrNotFound},
		{"unknown.tail1234.ts.net", "", ErrNotFound},
		{"example.com", "", ErrNotTailnet},
		{"192.168.1.5", "", ErrNotTailnet},
		{"8.8.8.8", "", ErrNotTailnet},
		{"localhost", "", ErrNotTailnet},
	}
	for _, c := range cases {
		got, err := Resolve(c.host, tailnet)
		if !errors.Is(err, c.err) {
			t.Errorf("Resolve(%q) error = %v, want %v", c.host, err, c.err)
			continue
		}
		if err == nil && got.String() != c.want {
			t.Errorf("Resolve(%q) = %v, want %v", c.host, got, c.want)
		}
	}
}

func TestResolveAmbiguousHostName(t *testing.T) {
	two := []Peer{
		{DNSName: "a.x.ts.net.", HostName: "box", IPs: []netip.Addr{ip("100.64.0.1")}},
		{DNSName: "b.x.ts.net.", HostName: "box", IPs: []netip.Addr{ip("100.64.0.2")}},
	}
	if _, err := Resolve("box", two); !errors.Is(err, ErrAmbiguous) {
		t.Fatalf("want ErrAmbiguous, got %v", err)
	}
}

func TestResolveIgnoresNonTailnetPeerAddresses(t *testing.T) {
	odd := []Peer{{DNSName: "odd.x.ts.net.", HostName: "odd", IPs: []netip.Addr{ip("203.0.113.9")}}}
	if _, err := Resolve("odd", odd); !errors.Is(err, ErrNotFound) {
		t.Fatalf("a peer without a tailnet address must not resolve, got %v", err)
	}
}
