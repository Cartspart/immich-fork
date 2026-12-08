package forkts

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"tailscale.com/client/local"
	"tailscale.com/envknob"
	"tailscale.com/ipn"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tsnet"

	"forktailscale/internal/authproxy"
	"forktailscale/internal/peers"
	"forktailscale/internal/routing"
	"forktailscale/internal/sealedstore"
)

// States reported to the app. They are strings so the Dart side can switch on them without a shared enum.
const (
	StateStopped          = "stopped"
	StateStarting         = "starting"
	StateNeedsLogin       = "needs_login"
	StateNeedsMachineAuth = "needs_machine_auth"
	StateRunning          = "running"
	StateError            = "error"
)

const (
	proxyUser         = "fork"
	waitRunningLimit  = 45 * time.Second
	peerCacheLifetime = 20 * time.Second
	maxLogLines       = 400
)

// status is what StatusJSON returns. It carries no secrets: the login URL is a one-time link that is useless
// without the user's own Tailscale sign-in.
type status struct {
	State    string   `json:"state"`
	LoginURL string   `json:"loginUrl,omitempty"`
	Error    string   `json:"error,omitempty"`
	IP       string   `json:"ip,omitempty"`
	Tailnet  string   `json:"tailnet,omitempty"`
	Health   []string `json:"health,omitempty"`
}

// Node is one embedded Tailscale device. Create it once per process with NewNode.
type Node struct {
	stateDir string
	sealer   Sealer

	mu       sync.Mutex
	st       status
	changed  chan struct{} // closed and replaced whenever st changes
	cancel   context.CancelFunc
	done     chan struct{} // closed when the run goroutine has finished
	srv      *tsnet.Server
	proxy    *authproxy.Server
	proxyPwd string
	logs     *ring // nil unless verbose logging was requested

	peerMu      sync.Mutex
	peerCache   []peers.Peer
	peerFetched time.Time
}

// NewNode prepares a node. Nothing is started and no file is touched until Start.
// stateDir should be a private, non-backed-up directory (Android's noBackupFilesDir).
func NewNode(stateDir string, sealer Sealer) *Node {
	return &Node{stateDir: stateDir, sealer: sealer, st: status{State: StateStopped}, changed: make(chan struct{})}
}

func (n *Node) set(update func(s *status)) {
	n.mu.Lock()
	update(&n.st)
	close(n.changed)
	n.changed = make(chan struct{})
	n.mu.Unlock()
}

// Start brings the node up in the background and returns at once; poll StatusJSON for progress.
// hostname is the device name shown in the Tailscale admin console. authKey may be empty: the node then asks for
// an interactive sign-in (state "needs_login" with a login URL). A key is only used when this device has no saved
// identity yet. verbose keeps Tailscale's internal log in memory (never on disk) for troubleshooting.
func (n *Node) Start(hostname, authKey string, verbose bool) (err error) {
	defer recoverToError(&err)
	n.mu.Lock()
	if n.cancel != nil {
		select {
		case <-n.done:
			// The previous run has ended by itself (it failed): clear it so this call starts afresh instead of being
			// ignored until the user switches Tailscale off and on again.
			n.cancel()
			n.cancel, n.done = nil, nil
		default:
			n.mu.Unlock()
			return nil // already running; the auth key is ignored
		}
	}
	if n.sealer == nil {
		n.mu.Unlock()
		return errors.New("no secure storage available")
	}
	hostname = sanitizeHostname(hostname)
	ctx, cancel := context.WithCancel(context.Background())
	n.cancel = cancel
	n.done = make(chan struct{})
	n.logs = nil
	if verbose {
		n.logs = &ring{max: maxLogLines}
	}
	n.st = status{State: StateStarting}
	close(n.changed)
	n.changed = make(chan struct{})
	logs := n.logs
	done := n.done
	n.mu.Unlock()

	go func() {
		defer close(done)
		defer func() {
			if r := recover(); r != nil {
				n.fail(fmt.Errorf("internal error: %v", r))
			}
		}()
		n.run(ctx, hostname, authKey, logs)
	}()
	return nil
}

func sanitizeHostname(h string) string {
	h = strings.ToLower(strings.TrimSpace(h))
	var b strings.Builder
	for _, c := range h {
		switch {
		case c >= 'a' && c <= 'z', c >= '0' && c <= '9':
			b.WriteRune(c)
		case c == '-' || c == ' ' || c == '_':
			b.WriteByte('-')
		}
	}
	out := strings.Trim(b.String(), "-")
	if len(out) > 40 {
		out = strings.Trim(out[:40], "-")
	}
	if out == "" {
		out = "immich-android"
	}
	return out
}

func (n *Node) fail(err error) {
	n.set(func(s *status) { s.State = StateError; s.Error = err.Error(); s.LoginURL = "" })
}

func (n *Node) run(ctx context.Context, hostname, authKey string, logs *ring) {
	// Belt and braces with the ts_omit_logtail build tag: never upload diagnostic logs to Tailscale.
	envknob.SetNoLogsNoSupport()

	store, err := sealedstore.New(filepath.Join(n.stateDir, "sealed"), n.sealer)
	if err != nil {
		n.fail(err)
		return
	}
	srv := &tsnet.Server{
		Dir:      filepath.Join(n.stateDir, "tsnet"),
		Store:    storeAdapter{store},
		Hostname: hostname,
		AuthKey:  authKey,
		// The login URL is delivered through the status instead; nothing is printed anywhere.
		UserLogf: func(string, ...any) {},
		Logf:     logs.logf(), // nil ring => discarded
	}
	if err := srv.Start(); err != nil {
		n.fail(fmt.Errorf("start: %w", err))
		_ = srv.Close()
		return
	}
	lc, err := srv.LocalClient()
	if err != nil {
		n.fail(fmt.Errorf("local client: %w", err))
		_ = srv.Close()
		return
	}

	pwd, err := randomHex(32)
	if err != nil {
		n.fail(err)
		_ = srv.Close()
		return
	}
	proxy, err := authproxy.Start(authproxy.Config{
		Username: proxyUser,
		Password: pwd,
		Allow:    routing.Allows,
		Dial:     func(c context.Context, host, port string) (net.Conn, error) { return n.dial(c, srv, lc, host, port) },
	})
	if err != nil {
		n.fail(fmt.Errorf("proxy: %w", err))
		_ = srv.Close()
		return
	}

	n.mu.Lock()
	n.srv, n.proxy, n.proxyPwd = srv, proxy, pwd
	n.mu.Unlock()

	n.watch(ctx, lc)

	// Stopped (or the bus ended): tear everything down.
	n.mu.Lock()
	n.srv, n.proxy, n.proxyPwd = nil, nil, ""
	n.mu.Unlock()
	_ = proxy.Close()
	_ = srv.Close()
}

// watch follows the node's state until ctx ends.
func (n *Node) watch(ctx context.Context, lc *local.Client) {
	for ctx.Err() == nil {
		w, err := lc.WatchIPNBus(ctx, ipn.NotifyInitialState)
		if err != nil {
			if ctx.Err() == nil {
				n.fail(fmt.Errorf("watch: %w", err))
			}
			return
		}
		for {
			note, err := w.Next()
			if err != nil {
				_ = w.Close()
				break // reconnect unless stopping
			}
			n.apply(ctx, lc, note)
		}
		select {
		case <-ctx.Done():
		case <-time.After(time.Second):
		}
	}
}

func (n *Node) apply(ctx context.Context, lc *local.Client, note ipn.Notify) {
	if note.ErrMessage != nil {
		msg := *note.ErrMessage
		n.set(func(s *status) { s.Error = msg })
	}
	if note.BrowseToURL != nil {
		url := *note.BrowseToURL
		n.set(func(s *status) { s.LoginURL = url })
	}
	if note.LoginFinished != nil {
		n.set(func(s *status) { s.LoginURL = "" })
	}
	if note.State == nil {
		return
	}
	switch *note.State {
	case ipn.Running:
		var ip, tailnet string
		var health []string
		if st, err := lc.StatusWithoutPeers(ctx); err == nil {
			ip, tailnet, health = summarize(st)
		}
		n.set(func(s *status) {
			s.State, s.LoginURL, s.Error, s.IP, s.Tailnet, s.Health = StateRunning, "", "", ip, tailnet, health
		})
	case ipn.NeedsLogin:
		n.set(func(s *status) { s.State, s.IP = StateNeedsLogin, "" })
	case ipn.NeedsMachineAuth:
		n.set(func(s *status) { s.State, s.LoginURL, s.IP = StateNeedsMachineAuth, "", "" })
	default: // Starting, Stopped, NoState
		n.set(func(s *status) { s.State, s.IP = StateStarting, "" })
	}
}

func summarize(st *ipnstate.Status) (ip, tailnet string, health []string) {
	for _, a := range st.TailscaleIPs {
		if a.Is4() {
			ip = a.String()
			break
		}
	}
	if ip == "" && len(st.TailscaleIPs) > 0 {
		ip = st.TailscaleIPs[0].String()
	}
	if st.CurrentTailnet != nil {
		tailnet = st.CurrentTailnet.Name
	}
	return ip, tailnet, st.Health
}

// dial is the proxy's way out: it waits for the node to be up, resolves host against the peer list only, and
// connects over the tailnet.
func (n *Node) dial(ctx context.Context, srv *tsnet.Server, lc *local.Client, host, port string) (net.Conn, error) {
	if err := n.waitRunning(ctx); err != nil {
		return nil, err
	}
	addr, err := n.resolve(ctx, lc, host)
	if err != nil {
		return nil, err
	}
	return srv.Dial(ctx, "tcp", net.JoinHostPort(addr.String(), port))
}

func (n *Node) resolve(ctx context.Context, lc *local.Client, host string) (addr netip.Addr, err error) {
	list, err := n.peerList(ctx, lc, false)
	if err == nil {
		if addr, err = peers.Resolve(host, list); !errors.Is(err, peers.ErrNotFound) {
			return addr, err
		}
	}
	// Not found in the cached list: a device may have been added since. Ask again once.
	list, err = n.peerList(ctx, lc, true)
	if err != nil {
		return addr, err
	}
	return peers.Resolve(host, list)
}

func (n *Node) peerList(ctx context.Context, lc *local.Client, force bool) ([]peers.Peer, error) {
	n.peerMu.Lock()
	defer n.peerMu.Unlock()
	if !force && n.peerCache != nil && time.Since(n.peerFetched) < peerCacheLifetime {
		return n.peerCache, nil
	}
	st, err := lc.Status(ctx)
	if err != nil {
		return nil, err
	}
	list := make([]peers.Peer, 0, len(st.Peer)+1)
	if st.Self != nil {
		list = append(list, peers.Peer{DNSName: st.Self.DNSName, HostName: st.Self.HostName, IPs: st.Self.TailscaleIPs})
	}
	for _, p := range st.Peer {
		list = append(list, peers.Peer{DNSName: p.DNSName, HostName: p.HostName, IPs: p.TailscaleIPs})
	}
	n.peerCache, n.peerFetched = list, time.Now()
	return list, nil
}

func (n *Node) waitRunning(ctx context.Context) error {
	deadline := time.NewTimer(waitRunningLimit)
	defer deadline.Stop()
	for {
		n.mu.Lock()
		state, ch := n.st.State, n.changed
		n.mu.Unlock()
		switch state {
		case StateRunning:
			return nil
		case StateNeedsLogin, StateNeedsMachineAuth:
			return errors.New("Tailscale is not signed in")
		case StateError, StateStopped:
			return errors.New("Tailscale is not running")
		}
		select {
		case <-ch:
		case <-ctx.Done():
			return ctx.Err()
		case <-deadline.C:
			return errors.New("Tailscale did not connect in time")
		}
	}
}

// Stop shuts the node down but keeps its identity, so Start signs back in without a new login.
func (n *Node) Stop() {
	n.mu.Lock()
	cancel, done := n.cancel, n.done
	n.cancel, n.done = nil, nil
	n.mu.Unlock()
	if cancel == nil {
		return
	}
	cancel()
	<-done
	n.peerMu.Lock()
	n.peerCache = nil
	n.peerMu.Unlock()
	n.set(func(s *status) { *s = status{State: StateStopped} })
}

// Logout removes this device from your tailnet (the server is told to forget it) and deletes the saved identity.
// If the server cannot be reached the error is returned and nothing is deleted; Reset forgets the identity locally.
func (n *Node) Logout() (err error) {
	defer recoverToError(&err)
	n.mu.Lock()
	srv := n.srv
	n.mu.Unlock()
	if srv == nil {
		return errors.New("start Tailscale first, so it can contact the server")
	}
	lc, err := srv.LocalClient()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	if err := lc.Logout(ctx); err != nil {
		return fmt.Errorf("sign-out failed: %w", err)
	}
	n.Stop()
	return n.wipe()
}

// Reset deletes the saved identity on this phone only. The device stays listed in the Tailscale admin console until
// you remove it there.
func (n *Node) Reset() (err error) {
	defer recoverToError(&err)
	n.Stop()
	return n.wipe()
}

func (n *Node) wipe() error {
	store, err := sealedstore.New(filepath.Join(n.stateDir, "sealed"), n.sealer)
	if err != nil {
		return err
	}
	return store.Wipe()
}

// StatusJSON returns the current status as JSON (see the status type).
func (n *Node) StatusJSON() string {
	n.mu.Lock()
	defer n.mu.Unlock()
	b, _ := json.Marshal(n.st)
	return string(b)
}

// ProxyAddress is "127.0.0.1:port" once the proxy is listening, otherwise "".
func (n *Node) ProxyAddress() string {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.proxy == nil {
		return ""
	}
	return n.proxy.Addr()
}

// ProxyUsername is the user name for the proxy's Basic authentication.
func (n *Node) ProxyUsername() string { return proxyUser }

// ProxyPassword is the random password for this run's proxy ("" while it is not running). It changes on every Start.
func (n *Node) ProxyPassword() string {
	n.mu.Lock()
	defer n.mu.Unlock()
	return n.proxyPwd
}

// VerboseLog returns the in-memory Tailscale log (empty unless Start was called with verbose=true).
func (n *Node) VerboseLog() string {
	n.mu.Lock()
	r := n.logs
	n.mu.Unlock()
	return r.String()
}

func randomHex(nBytes int) (string, error) {
	b := make([]byte, nBytes)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return hex.EncodeToString(b), nil
}
