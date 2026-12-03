package rules

import (
	"errors"
	"path/filepath"
	"testing"

	"github.com/company/proxycore-internal/engine/internal/model"
)

func TestEngine_MatchRegexAndSubstring(t *testing.T) {
	eng, err := NewEngine("")
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}

	// Regex rule
	_, err = eng.Create(model.MapLocalRule{
		Name:         "Regex User Detail",
		Enabled:      true,
		Method:       "GET",
		URLPattern:   `^https://api\.company\.com/v1/users/\d+$`,
		StatusCode:   200,
		ResponseBody: `{"user":"regex"}`,
	})
	if err != nil {
		t.Fatalf("create regex rule failed: %v", err)
	}

	// Substring rule (also invalid regex characters like '[' still work via substring fallback)
	_, err = eng.Create(model.MapLocalRule{
		Name:         "Substring Checkout",
		Enabled:      true,
		Method:       "ANY",
		URLPattern:   "/v1/cart/checkout",
		StatusCode:   200,
		ResponseBody: `{"mocked":true}`,
	})
	if err != nil {
		t.Fatalf("create substring rule failed: %v", err)
	}

	if matched, ok := eng.Match("GET", "https://api.company.com/v1/users/42"); !ok || matched.Name != "Regex User Detail" {
		t.Fatalf("expected regex match, got ok=%v matched=%+v", ok, matched)
	}
	if _, ok := eng.Match("GET", "https://api.company.com/v1/users/abc"); ok {
		t.Fatalf("expected non-numeric user path not to match regex")
	}

	if matched, ok := eng.Match("POST", "https://api-staging.company.com/v1/cart/checkout?dryRun=1"); !ok || matched.Name != "Substring Checkout" {
		t.Fatalf("expected substring + ANY method match, got ok=%v matched=%+v", ok, matched)
	}
}

func TestEngine_EnableDisableAndMethodFilter(t *testing.T) {
	eng, err := NewEngine("")
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}

	created, err := eng.Create(model.MapLocalRule{
		Name:         "Disabled Initially",
		Enabled:      false,
		Method:       "POST",
		URLPattern:   "/v1/orders",
		StatusCode:   503,
		ResponseBody: `{"error":"MAINTENANCE"}`,
	})
	if err != nil {
		t.Fatalf("create failed: %v", err)
	}

	// Disabled rule must not match.
	if _, ok := eng.Match("POST", "https://api.company.com/v1/orders"); ok {
		t.Fatalf("expected disabled rule not to match")
	}

	// Enable rule and verify method filtering.
	created.Enabled = true
	if _, err := eng.Update(created.ID, created); err != nil {
		t.Fatalf("update failed: %v", err)
	}

	if _, ok := eng.Match("GET", "https://api.company.com/v1/orders"); ok {
		t.Fatalf("expected GET not to match POST-only rule")
	}
	if matched, ok := eng.Match("POST", "https://api.company.com/v1/orders"); !ok || matched.StatusCode != 503 {
		t.Fatalf("expected POST to match enabled rule, got ok=%v matched=%+v", ok, matched)
	}

	// Disable again and confirm no match.
	created.Enabled = false
	if _, err := eng.Update(created.ID, created); err != nil {
		t.Fatalf("disable failed: %v", err)
	}
	if _, ok := eng.Match("POST", "https://api.company.com/v1/orders"); ok {
		t.Fatalf("expected re-disabled rule not to match")
	}
}

func TestEngine_CRUDAndPersistence(t *testing.T) {
	persistFile := filepath.Join(t.TempDir(), "rules.json")
	eng, err := NewEngine(persistFile)
	if err != nil {
		t.Fatalf("NewEngine failed: %v", err)
	}

	r1, err := eng.Create(model.MapLocalRule{
		Name:         "Feature Flags",
		Enabled:      true,
		Method:       "",
		URLPattern:   "/v1/feature-flags",
		StatusCode:   200,
		ResponseBody: `{"beta":true}`,
	})
	if err != nil {
		t.Fatalf("Create failed: %v", err)
	}
	if r1.Method != "ANY" {
		t.Fatalf("expected empty method to normalize to ANY, got %s", r1.Method)
	}

	// Reload from disk into a fresh Engine instance.
	reloaded, err := NewEngine(persistFile)
	if err != nil {
		t.Fatalf("reload failed: %v", err)
	}
	if got := reloaded.GetAll(); len(got) != 1 || got[0].ID != r1.ID {
		t.Fatalf("expected 1 persisted rule after reload, got %+v", got)
	}

	if err := reloaded.Delete(r1.ID); err != nil {
		t.Fatalf("Delete failed: %v", err)
	}
	if err := reloaded.Delete("non-existent"); !errors.Is(err, ErrRuleNotFound) {
		t.Fatalf("expected ErrRuleNotFound, got %v", err)
	}
}
