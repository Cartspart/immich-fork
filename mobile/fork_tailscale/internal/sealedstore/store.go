// Package sealedstore keeps the Tailscale node's secrets (its machine and node keys) on disk only in encrypted form.
//
// The encryption itself is done by a Sealer supplied by the app. On Android that is a key inside the Android
// Keystore, which never leaves the secure hardware or system process, so the files here are useless on their own:
// copying them off the phone (a backup, a file-system dump, a rooted-device copy of the app folder) reveals nothing.
//
// Failure is closed: a file that cannot be opened (wrong key, tampering, a swapped file) is an error, never
// silently treated as "no state", because that would quietly create a second device identity.
package sealedstore

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sync"
)

// Sealer encrypts and authenticates data. aad is bound to the ciphertext, so a blob cannot be moved to another slot.
type Sealer interface {
	Seal(plain []byte, aad string) ([]byte, error)
	Open(sealed []byte, aad string) ([]byte, error)
}

// ErrNotExist is returned by Read when nothing is stored under the id.
var ErrNotExist = errors.New("sealedstore: no state with that id")

// Store is a directory of sealed files, one per id.
type Store struct {
	dir    string
	sealer Sealer
	mu     sync.Mutex
}

// New creates the directory (mode 0700) when needed.
func New(dir string, sealer Sealer) (*Store, error) {
	if sealer == nil {
		return nil, errors.New("sealedstore: a Sealer is required (refusing to store secrets in plain text)")
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	return &Store{dir: dir, sealer: sealer}, nil
}

// path hashes the id: ids are arbitrary text from the Tailscale library, and the hash cannot escape the directory.
func (s *Store) path(id string) string {
	sum := sha256.Sum256([]byte(id))
	return filepath.Join(s.dir, hex.EncodeToString(sum[:])+".sealed")
}

// Read returns the decrypted bytes for id, or ErrNotExist.
func (s *Store) Read(id string) ([]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	sealed, err := os.ReadFile(s.path(id))
	if errors.Is(err, os.ErrNotExist) {
		return nil, ErrNotExist
	}
	if err != nil {
		return nil, err
	}
	plain, err := s.sealer.Open(sealed, id)
	if err != nil {
		return nil, fmt.Errorf("sealedstore: cannot open stored state (key changed or file damaged): %w", err)
	}
	return plain, nil
}

// Write encrypts and stores bs under id. A nil bs deletes the entry. The write is atomic: a crash leaves either the
// old or the new file, never a half-written one.
func (s *Store) Write(id string, bs []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	target := s.path(id)
	if bs == nil {
		if err := os.Remove(target); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
		return nil
	}
	sealed, err := s.sealer.Seal(bs, id)
	if err != nil {
		return fmt.Errorf("sealedstore: cannot seal state: %w", err)
	}
	tmp, err := os.CreateTemp(s.dir, ".tmp-*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	cleanup := func() { _ = os.Remove(tmpName) }
	if err := tmp.Chmod(0o600); err != nil {
		tmp.Close()
		cleanup()
		return err
	}
	if _, err := tmp.Write(sealed); err != nil {
		tmp.Close()
		cleanup()
		return err
	}
	if err := tmp.Sync(); err != nil {
		tmp.Close()
		cleanup()
		return err
	}
	if err := tmp.Close(); err != nil {
		cleanup()
		return err
	}
	if err := os.Rename(tmpName, target); err != nil {
		cleanup()
		return err
	}
	return nil
}

// Wipe deletes every stored entry (sign-out, or a reset after the key was lost).
func (s *Store) Wipe() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	entries, err := os.ReadDir(s.dir)
	if err != nil {
		return err
	}
	var firstErr error
	for _, e := range entries {
		if err := os.RemoveAll(filepath.Join(s.dir, e.Name())); err != nil && firstErr == nil {
			firstErr = err
		}
	}
	return firstErr
}
