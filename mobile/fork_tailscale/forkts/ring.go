package forkts

import (
	"fmt"
	"strings"
	"sync"
)

// ring keeps the last few log lines in memory. It is only created when verbose logging is on, and it is never
// written to disk: the lines can contain addresses and device names.
type ring struct {
	mu    sync.Mutex
	max   int
	lines []string
}

// logf returns a Logf-style function, or nil for a nil ring (nil makes tsnet discard its log).
func (r *ring) logf() func(string, ...any) {
	if r == nil {
		return nil
	}
	return func(format string, args ...any) {
		line := fmt.Sprintf(format, args...)
		if len(line) > 600 {
			line = line[:600] + "…"
		}
		r.mu.Lock()
		r.lines = append(r.lines, line)
		if len(r.lines) > r.max {
			r.lines = r.lines[len(r.lines)-r.max:]
		}
		r.mu.Unlock()
	}
}

func (r *ring) String() string {
	if r == nil {
		return ""
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	return strings.Join(r.lines, "\n")
}
