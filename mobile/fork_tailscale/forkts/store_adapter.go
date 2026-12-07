package forkts

import (
	"errors"

	"tailscale.com/ipn"

	"forktailscale/internal/sealedstore"
)

// storeAdapter lets the sealed store serve as tsnet's ipn.StateStore.
type storeAdapter struct{ s *sealedstore.Store }

func (a storeAdapter) ReadState(id ipn.StateKey) ([]byte, error) {
	b, err := a.s.Read(string(id))
	if errors.Is(err, sealedstore.ErrNotExist) {
		return nil, ipn.ErrStateNotExist
	}
	return b, err
}

func (a storeAdapter) WriteState(id ipn.StateKey, bs []byte) error {
	return a.s.Write(string(id), bs)
}
