package routing

import (
	"encoding/json"
	"os"
	"testing"
)

// The same file drives the Dart test, so the two implementations stay identical.
func TestAllowsMatchesSharedCases(t *testing.T) {
	raw, err := os.ReadFile("../../testdata/routing_cases.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases []struct {
		Host  string `json:"host"`
		Allow bool   `json:"allow"`
	}
	if err := json.Unmarshal(raw, &cases); err != nil {
		t.Fatal(err)
	}
	for _, c := range cases {
		if got := Allows(c.Host); got != c.Allow {
			t.Errorf("Allows(%q) = %v, want %v", c.Host, got, c.Allow)
		}
	}
}
