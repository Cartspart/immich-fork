package authproxy

import (
	"bufio"
	"context"
	"encoding/base64"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

const (
	user = "fork"
	pass = "0123456789abcdef0123456789abcdef0123456789abcdef" // 48 chars
)

// harness: a backend that stands for the home server, and a proxy whose Dial always connects to it.
type harness struct {
	backend *httptest.Server
	proxy   *Server
	dialed  chan string
}

func newHarness(t *testing.T, handler http.Handler) *harness {
	t.Helper()
	h := &harness{backend: httptest.NewServer(handler), dialed: make(chan string, 16)}
	t.Cleanup(h.backend.Close)
	p, err := Start(Config{
		Username: user, Password: pass,
		Allow: func(host string) bool { return host == "homeserver" },
		Dial: func(ctx context.Context, host, port string) (net.Conn, error) {
			h.dialed <- host + ":" + port
			var d net.Dialer
			return d.DialContext(ctx, "tcp", h.backend.Listener.Addr().String())
		},
		MaxConns: 4,
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { p.Close() })
	h.proxy = p
	return h
}

func (h *harness) client(creds string) *http.Client {
	u, _ := url.Parse("http://" + creds + h.proxy.Addr())
	return &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(u)}, Timeout: 5 * time.Second}
}

func basic(u, p string) string { return "Basic " + base64.StdEncoding.EncodeToString([]byte(u+":"+p)) }

func TestRejectsMissingOrWrongPassword(t *testing.T) {
	h := newHarness(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "secret") }))
	for name, creds := range map[string]string{"none": "", "wrong": user + ":nope@", "wrong user": "other:" + pass + "@"} {
		resp, err := h.client(creds).Get("http://homeserver/")
		if err == nil {
			// Go's transport surfaces a 407 from the proxy as the response itself for plain http.
			defer resp.Body.Close()
			if resp.StatusCode != http.StatusProxyAuthRequired {
				t.Errorf("%s: status %d, want 407", name, resp.StatusCode)
			}
		}
	}
	select {
	case d := <-h.dialed:
		t.Fatalf("an unauthenticated request caused a dial to %s", d)
	default:
	}
}

func TestForwardsPlainHTTP(t *testing.T) {
	h := newHarness(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Proxy-Authorization") != "" {
			t.Error("the proxy password leaked to the server")
		}
		io.WriteString(w, "hello "+r.URL.Path+" "+r.Host)
	}))
	resp, err := h.client(user + ":" + pass + "@").Get("http://homeserver:2283/api/ping")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	if string(body) != "hello /api/ping homeserver:2283" {
		t.Fatalf("body %q", body)
	}
	if d := <-h.dialed; d != "homeserver:2283" {
		t.Fatalf("dialed %q", d)
	}
}

func TestRefusesHostsOutsideTheTailnet(t *testing.T) {
	h := newHarness(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "x") }))
	resp, err := h.client(user + ":" + pass + "@").Get("http://example.com/")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("status %d, want 403", resp.StatusCode)
	}
	select {
	case d := <-h.dialed:
		t.Fatalf("dialed %s", d)
	default:
	}
}

func rawRequest(t *testing.T, addr, req string) (*bufio.Reader, net.Conn) {
	t.Helper()
	c, err := net.DialTimeout("tcp", addr, 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	c.SetDeadline(time.Now().Add(5 * time.Second))
	io.WriteString(c, req)
	return bufio.NewReader(c), c
}

func TestOriginFormRequestsAreRefused(t *testing.T) {
	h := newHarness(t, http.NotFoundHandler())
	r, c := rawRequest(t, h.proxy.Addr(), "GET /api HTTP/1.1\r\nHost: homeserver\r\nProxy-Authorization: "+basic(user, pass)+"\r\n\r\n")
	defer c.Close()
	line, _ := r.ReadString('\n')
	if !strings.Contains(line, " 400 ") {
		t.Fatalf("got %q, want 400 (the port must not act like a web server)", line)
	}
}

func TestConnectTunnel(t *testing.T) {
	// A raw echo backend, as an https server would look to the tunnel.
	echo, _ := net.Listen("tcp", "127.0.0.1:0")
	defer echo.Close()
	go func() {
		for {
			c, err := echo.Accept()
			if err != nil {
				return
			}
			go func() { defer c.Close(); io.Copy(c, c) }()
		}
	}()
	p, err := Start(Config{
		Username: user, Password: pass,
		Allow: func(h string) bool { return h == "homeserver" },
		Dial: func(ctx context.Context, host, port string) (net.Conn, error) {
			var d net.Dialer
			return d.DialContext(ctx, "tcp", echo.Addr().String())
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	// The bytes after the headers are sent in the same write, to prove read-ahead data is not lost.
	r, c := rawRequest(t, p.Addr(), "CONNECT homeserver:443 HTTP/1.1\r\nHost: homeserver:443\r\nProxy-Authorization: "+basic(user, pass)+"\r\n\r\nearly-bytes")
	defer c.Close()
	status, _ := r.ReadString('\n')
	if !strings.Contains(status, " 200 ") {
		t.Fatalf("status %q", status)
	}
	for {
		l, _ := r.ReadString('\n')
		if l == "\r\n" || l == "" {
			break
		}
	}
	io.WriteString(c, "-and-more")
	got := make([]byte, len("early-bytes-and-more"))
	if _, err := io.ReadFull(r, got); err != nil || string(got) != "early-bytes-and-more" {
		t.Fatalf("echo %q, %v", got, err)
	}

	// Not allowed, and not authenticated.
	r2, c2 := rawRequest(t, p.Addr(), "CONNECT evil.example.com:443 HTTP/1.1\r\nHost: evil.example.com:443\r\nProxy-Authorization: "+basic(user, pass)+"\r\n\r\n")
	defer c2.Close()
	if l, _ := r2.ReadString('\n'); !strings.Contains(l, " 403 ") {
		t.Fatalf("got %q, want 403", l)
	}
	r3, c3 := rawRequest(t, p.Addr(), "CONNECT homeserver:443 HTTP/1.1\r\nHost: homeserver:443\r\n\r\n")
	defer c3.Close()
	if l, _ := r3.ReadString('\n'); !strings.Contains(l, " 407 ") {
		t.Fatalf("got %q, want 407", l)
	}
}

func TestWebSocketStyleUpgrade(t *testing.T) {
	h := newHarness(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.EqualFold(r.Header.Get("Upgrade"), "echo") {
			http.Error(w, "no upgrade", 400)
			return
		}
		conn, buf, _ := w.(http.Hijacker).Hijack()
		defer conn.Close()
		io.WriteString(buf, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: echo\r\n\r\n")
		buf.Flush()
		io.Copy(conn, buf)
	}))
	r, c := rawRequest(t, h.proxy.Addr(), "GET http://homeserver/socket HTTP/1.1\r\nHost: homeserver\r\nConnection: Upgrade\r\nUpgrade: echo\r\nProxy-Authorization: "+basic(user, pass)+"\r\n\r\n")
	defer c.Close()
	status, _ := r.ReadString('\n')
	if !strings.Contains(status, " 101 ") {
		t.Fatalf("status %q", status)
	}
	for {
		l, _ := r.ReadString('\n')
		if l == "\r\n" || l == "" {
			break
		}
	}
	io.WriteString(c, "ping")
	got := make([]byte, 4)
	if _, err := io.ReadFull(r, got); err != nil || string(got) != "ping" {
		t.Fatalf("echo %q, %v", got, err)
	}
}

func TestConnectionLimit(t *testing.T) {
	block := make(chan struct{})
	h := newHarness(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { <-block; io.WriteString(w, "x") }))
	defer close(block)
	// MaxConns is 4: hold four requests, the fifth must be refused with 503.
	for i := 0; i < 4; i++ {
		go func() {
			r, c := rawRequest(t, h.proxy.Addr(), "GET http://homeserver/ HTTP/1.1\r\nHost: homeserver\r\nProxy-Authorization: "+basic(user, pass)+"\r\n\r\n")
			defer c.Close()
			r.ReadString('\n')
		}()
	}
	time.Sleep(500 * time.Millisecond)
	r, c := rawRequest(t, h.proxy.Addr(), "GET http://homeserver/ HTTP/1.1\r\nHost: homeserver\r\nProxy-Authorization: "+basic(user, pass)+"\r\n\r\n")
	defer c.Close()
	if l, _ := r.ReadString('\n'); !strings.Contains(l, " 503 ") {
		t.Fatalf("got %q, want 503", l)
	}
}

func TestOnlyListensOnLoopbackAndNeedsAStrongPassword(t *testing.T) {
	h := newHarness(t, http.NotFoundHandler())
	host, _, _ := net.SplitHostPort(h.proxy.Addr())
	if host != "127.0.0.1" {
		t.Fatalf("listens on %s", host)
	}
	if _, err := Start(Config{Username: "u", Password: "short", Allow: func(string) bool { return true }, Dial: nil}); err == nil {
		t.Fatal("a weak password must be refused")
	}
}

func TestPortDenied(t *testing.T) {
	for _, p := range []string{"22", "3389", "5432", "6379", "445", "0", "65536", "", "abc", "-1", "123456"} {
		if !PortDenied(p) {
			t.Errorf("port %q should be denied", p)
		}
	}
	for _, p := range []string{"80", "443", "2283", "8080", "8443", "65535", "1"} {
		if PortDenied(p) {
			t.Errorf("port %q should be allowed", p)
		}
	}
}

func TestRefusesSensitivePortsOnTailnetHosts(t *testing.T) {
	h := newHarness(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "x") }))

	// plain HTTP to a denied port
	resp, err := h.client(user + ":" + pass + "@").Get("http://homeserver:22/")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("http: status %d, want 403", resp.StatusCode)
	}

	// a CONNECT tunnel to a denied port
	r, c := rawRequest(t, h.proxy.Addr(),
		"CONNECT homeserver:5432 HTTP/1.1\r\nHost: homeserver:5432\r\nProxy-Authorization: "+basic(user, pass)+"\r\n\r\n")
	defer c.Close()
	line, _ := r.ReadString('\n')
	if !strings.Contains(line, "403") {
		t.Fatalf("connect: got %q, want 403", line)
	}

	select {
	case d := <-h.dialed:
		t.Fatalf("dialed %s", d)
	default:
	}

	// the normal Immich port still works
	resp, err = h.client(user + ":" + pass + "@").Get("http://homeserver:2283/")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("immich port: status %d, want 200", resp.StatusCode)
	}
}
