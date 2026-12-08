// Package authproxy is the small HTTP proxy that lets the rest of the app (OkHttp, Dart's HttpClient) use the
// embedded Tailscale node without a system VPN.
//
// Threat model: any app on the phone can open a connection to 127.0.0.1. So the proxy
//   - listens on the IPv4 loopback address only, on a random port,
//   - requires a random 256-bit password (Proxy-Authorization), compared in constant time,
//   - only forwards to hosts the routing rule accepts (tailnet names and addresses), and re-checks at dial time,
//   - refuses ports used for remote administration and databases (the app only ever speaks HTTP to Immich),
//   - hands out no information in its error replies,
//   - and limits concurrent connections.
//
// It speaks the two things clients need: CONNECT (https and anything tunnelled) and plain-HTTP forwarding, including
// protocol upgrades (WebSocket).
package authproxy

import (
	"bufio"
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"strings"
	"sync"
	"time"
)

// Config is everything the proxy needs; nothing is read from the environment.
type Config struct {
	Username string
	Password string
	// Allow says whether a host may be reached at all. It is called for every request and again at dial time.
	Allow func(host string) bool
	// Dial opens a connection to host:port over the tailnet. host may be a name; resolving it is Dial's job.
	Dial func(ctx context.Context, host, port string) (net.Conn, error)
	// AllowPort says whether a destination port may be used. Default: everything except PortDenied. It is checked
	// together with Allow, so a request can only reach a tailnet host on a port the app has a reason to use.
	AllowPort func(port string) bool
	// MaxConns caps simultaneous requests and tunnels. Default 256.
	MaxConns int
	// DialTimeout caps how long opening one connection may take. Default 30 seconds.
	DialTimeout time.Duration
}

// Server is a running proxy.
type Server struct {
	cfg       Config
	ln        net.Listener
	srv       *http.Server
	sem       chan struct{}
	want      []byte // the exact Proxy-Authorization header value that is accepted
	transport *http.Transport
	closeOnce sync.Once
}

// Start listens on 127.0.0.1 on a random port.
func Start(cfg Config) (*Server, error) {
	if cfg.Username == "" || len(cfg.Password) < 32 {
		return nil, errors.New("authproxy: refusing to start without a strong password")
	}
	if cfg.Allow == nil || cfg.Dial == nil {
		return nil, errors.New("authproxy: Allow and Dial are required")
	}
	if cfg.AllowPort == nil {
		cfg.AllowPort = func(port string) bool { return !PortDenied(port) }
	}
	if cfg.MaxConns <= 0 {
		cfg.MaxConns = 256
	}
	if cfg.DialTimeout <= 0 {
		cfg.DialTimeout = 30 * time.Second
	}
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	s := &Server{
		cfg:  cfg,
		ln:   ln,
		sem:  make(chan struct{}, cfg.MaxConns),
		want: []byte("Basic " + base64.StdEncoding.EncodeToString([]byte(cfg.Username+":"+cfg.Password))),
	}
	s.transport = &http.Transport{
		// The only way out is Dial, and Dial only reaches the tailnet.
		DialContext: func(ctx context.Context, _, addr string) (net.Conn, error) {
			host, port, err := net.SplitHostPort(addr)
			if err != nil || !cfg.Allow(host) || !cfg.AllowPort(port) {
				return nil, errors.New("destination not allowed")
			}
			return cfg.Dial(ctx, host, port)
		},
		Proxy:                 nil,
		DisableCompression:    true, // pass bytes through untouched
		MaxIdleConns:          32,
		IdleConnTimeout:       60 * time.Second,
		ResponseHeaderTimeout: 5 * time.Minute, // large uploads: the server answers after reading the body
	}
	s.srv = &http.Server{
		Handler:           s,
		ReadHeaderTimeout: 15 * time.Second,
		ErrorLog:          log.New(io.Discard, "", 0),
	}
	go func() { _ = s.srv.Serve(ln) }()
	return s, nil
}

// Addr is "127.0.0.1:port".
func (s *Server) Addr() string { return s.ln.Addr().String() }

// Close stops the proxy and drops open tunnels.
func (s *Server) Close() error {
	var err error
	s.closeOnce.Do(func() {
		err = s.srv.Close()
		s.transport.CloseIdleConnections()
	})
	return err
}

func (s *Server) authorized(r *http.Request) bool {
	got := []byte(r.Header.Get("Proxy-Authorization"))
	// Hash first so the comparison time does not depend on how many leading bytes were right or on the length.
	a, b := sha256.Sum256(got), sha256.Sum256(s.want)
	return subtle.ConstantTimeCompare(a[:], b[:]) == 1
}

func deny(w http.ResponseWriter, code int) {
	w.Header().Set("Content-Length", "0")
	w.Header().Set("Connection", "close")
	w.WriteHeader(code)
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if !s.authorized(r) {
		time.Sleep(250 * time.Millisecond) // slows down guessing; the password is 256 bits anyway
		w.Header().Set("Proxy-Authenticate", `Basic realm="fork-tailscale"`)
		deny(w, http.StatusProxyAuthRequired)
		return
	}
	select {
	case s.sem <- struct{}{}:
		defer func() { <-s.sem }()
	default:
		deny(w, http.StatusServiceUnavailable)
		return
	}
	if r.Method == http.MethodConnect {
		s.connect(w, r)
		return
	}
	s.forward(w, r)
}

func (s *Server) connect(w http.ResponseWriter, r *http.Request) {
	host, port, err := net.SplitHostPort(r.Host)
	if err != nil || !s.cfg.Allow(host) || !s.cfg.AllowPort(port) {
		deny(w, http.StatusForbidden)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), s.cfg.DialTimeout)
	upstream, err := s.cfg.Dial(ctx, host, port)
	cancel()
	if err != nil {
		deny(w, http.StatusBadGateway)
		return
	}
	hj, ok := w.(http.Hijacker)
	if !ok {
		upstream.Close()
		deny(w, http.StatusInternalServerError)
		return
	}
	client, buf, err := hj.Hijack()
	if err != nil {
		upstream.Close()
		return
	}
	if _, err := io.WriteString(client, "HTTP/1.1 200 Connection Established\r\n\r\n"); err != nil {
		client.Close()
		upstream.Close()
		return
	}
	pipe(client, buf.Reader, upstream)
}

// pipe copies both ways until either side ends, then closes both. clientIn carries any bytes the HTTP server had
// already read ahead from the client.
func pipe(client net.Conn, clientIn *bufio.Reader, upstream net.Conn) {
	var wg sync.WaitGroup
	wg.Add(2)
	go func() {
		defer wg.Done()
		_, _ = io.Copy(upstream, clientIn)
		closeWrite(upstream)
	}()
	go func() {
		defer wg.Done()
		_, _ = io.Copy(client, upstream)
		closeWrite(client)
	}()
	wg.Wait()
	client.Close()
	upstream.Close()
}

func closeWrite(c net.Conn) {
	if cw, ok := c.(interface{ CloseWrite() error }); ok {
		_ = cw.CloseWrite()
		return
	}
	_ = c.Close()
}

func (s *Server) forward(w http.ResponseWriter, r *http.Request) {
	// A proxy request carries the full URL. A plain path ("GET /") would make this port behave like a web server.
	if !r.URL.IsAbs() || !strings.EqualFold(r.URL.Scheme, "http") || r.URL.Host == "" {
		deny(w, http.StatusBadRequest)
		return
	}
	port := r.URL.Port()
	if port == "" {
		port = "80"
	}
	if !s.cfg.Allow(r.URL.Hostname()) || !s.cfg.AllowPort(port) {
		deny(w, http.StatusForbidden)
		return
	}
	rp := &httputil.ReverseProxy{
		Rewrite: func(pr *httputil.ProxyRequest) {
			pr.Out.Header.Del("Proxy-Authorization")
			pr.Out.Header.Del("Proxy-Connection")
		},
		Transport:     s.transport,
		FlushInterval: -1, // stream; do not buffer (event streams, large downloads)
		ErrorLog:      log.New(io.Discard, "", 0),
		ErrorHandler: func(w http.ResponseWriter, _ *http.Request, _ error) {
			deny(w, http.StatusBadGateway)
		},
	}
	rp.ServeHTTP(w, r)
}

// deniedPorts are services the app has no business talking to on your other devices: remote shells and desktops, file
// sharing, mail, databases and container APIs. Immich's own database and cache ports are in the list on purpose: the
// app only ever uses Immich's web port, so a redirect or a bug can never turn this proxy into a way to poke at them.
var deniedPorts = map[string]bool{
	"22": true, "23": true, "25": true, "110": true, "135": true, "137": true, "138": true, "139": true,
	"143": true, "445": true, "465": true, "587": true, "993": true, "995": true, "1433": true, "2049": true,
	"2375": true, "2376": true, "3306": true, "3389": true, "5432": true, "5900": true, "5901": true,
	"5985": true, "5986": true, "6379": true, "9200": true, "11211": true, "27017": true,
}

// PortDenied reports whether port (a decimal string) is one the proxy never connects to. A port that is not a number
// in 1-65535 is denied too.
func PortDenied(port string) bool {
	if deniedPorts[port] {
		return true
	}
	n := 0
	if port == "" || len(port) > 5 {
		return true
	}
	for _, c := range port {
		if c < '0' || c > '9' {
			return true
		}
		n = n*10 + int(c-'0')
	}
	return n < 1 || n > 65535
}
