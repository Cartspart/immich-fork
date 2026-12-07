package sealedstore

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

// testSealer is AES-256-GCM with the id as additional data, like the Android Keystore sealer.
type testSealer struct{ aead cipher.AEAD }

func newTestSealer(t *testing.T) *testSealer {
	key := make([]byte, 32)
	if _, err := rand.Read(key); err != nil {
		t.Fatal(err)
	}
	block, _ := aes.NewCipher(key)
	aead, _ := cipher.NewGCM(block)
	return &testSealer{aead}
}

func (s *testSealer) Seal(plain []byte, aad string) ([]byte, error) {
	nonce := make([]byte, s.aead.NonceSize())
	_, _ = rand.Read(nonce)
	return s.aead.Seal(nonce, nonce, plain, []byte(aad)), nil
}

func (s *testSealer) Open(sealed []byte, aad string) ([]byte, error) {
	n := s.aead.NonceSize()
	if len(sealed) < n {
		return nil, errors.New("short")
	}
	return s.aead.Open(nil, sealed[:n], sealed[n:], []byte(aad))
}

func TestRoundTripAndNothingInPlainText(t *testing.T) {
	dir := t.TempDir()
	st, err := New(filepath.Join(dir, "s"), newTestSealer(t))
	if err != nil {
		t.Fatal(err)
	}
	secret := []byte("super-secret-node-key-0123456789")
	if err := st.Write("machinekey", secret); err != nil {
		t.Fatal(err)
	}
	got, err := st.Read("machinekey")
	if err != nil || !bytes.Equal(got, secret) {
		t.Fatalf("read back: %q, %v", got, err)
	}
	files, _ := os.ReadDir(filepath.Join(dir, "s"))
	if len(files) != 1 {
		t.Fatalf("want exactly one file (no temp leftovers), got %d", len(files))
	}
	raw, _ := os.ReadFile(filepath.Join(dir, "s", files[0].Name()))
	if bytes.Contains(raw, []byte("super-secret")) || bytes.Contains(raw, []byte("machinekey")) {
		t.Fatal("the file on disk contains plain text")
	}
	info, _ := os.Stat(filepath.Join(dir, "s", files[0].Name()))
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("file mode %v, want 0600", info.Mode().Perm())
	}
}

func TestMissingIsNotExistButDamageIsAnError(t *testing.T) {
	dir := t.TempDir()
	st, _ := New(dir, newTestSealer(t))
	if _, err := st.Read("nothing"); !errors.Is(err, ErrNotExist) {
		t.Fatalf("want ErrNotExist, got %v", err)
	}
	_ = st.Write("k", []byte("v"))
	files, _ := os.ReadDir(dir)
	p := filepath.Join(dir, files[0].Name())
	raw, _ := os.ReadFile(p)
	raw[len(raw)-1] ^= 0xff // flip one bit of the tag
	_ = os.WriteFile(p, raw, 0o600)
	if _, err := st.Read("k"); err == nil || errors.Is(err, ErrNotExist) {
		t.Fatalf("tampered file must be a hard error, got %v", err)
	}
}

func TestBlobCannotBeSwappedBetweenIds(t *testing.T) {
	dir := t.TempDir()
	st, _ := New(dir, newTestSealer(t))
	_ = st.Write("a", []byte("A"))
	_ = st.Write("b", []byte("B"))
	if err := os.Rename(st.path("a"), st.path("b")); err != nil {
		t.Fatal(err)
	}
	if _, err := st.Read("b"); err == nil {
		t.Fatal("a blob sealed for id a must not open as id b")
	}
}

func TestDeleteAndWipe(t *testing.T) {
	dir := t.TempDir()
	st, _ := New(dir, newTestSealer(t))
	_ = st.Write("a", []byte("A"))
	_ = st.Write("b", []byte("B"))
	if err := st.Write("a", nil); err != nil {
		t.Fatal(err)
	}
	if _, err := st.Read("a"); !errors.Is(err, ErrNotExist) {
		t.Fatalf("deleted entry still readable: %v", err)
	}
	if err := st.Write("never-existed", nil); err != nil {
		t.Fatalf("deleting a missing entry must not fail: %v", err)
	}
	if err := st.Wipe(); err != nil {
		t.Fatal(err)
	}
	if files, _ := os.ReadDir(dir); len(files) != 0 {
		t.Fatalf("wipe left %d files", len(files))
	}
}

func TestIdsCannotEscapeTheDirectory(t *testing.T) {
	dir := t.TempDir()
	st, _ := New(filepath.Join(dir, "s"), newTestSealer(t))
	if err := st.Write("../../evil", []byte("x")); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(dir, "evil")); err == nil {
		t.Fatal("wrote outside the store directory")
	}
}

func TestRefusesToWorkWithoutASealer(t *testing.T) {
	if _, err := New(t.TempDir(), nil); err == nil {
		t.Fatal("a nil sealer would mean plain-text secrets")
	}
}
