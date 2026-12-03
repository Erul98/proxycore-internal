package rules

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"

	"github.com/company/proxycore-internal/engine/internal/model"
	"github.com/google/uuid"
)

var ErrRuleNotFound = errors.New("map local rule not found")

type compiledRule struct {
	rule  model.MapLocalRule
	regex *regexp.Regexp
}

// Engine manages Map Local rules with compiled regex + literal substring matching and JSON persistence.
type Engine struct {
	mu          sync.RWMutex
	rules       []compiledRule
	persistPath string
}

// NewEngine initializes the rule engine and loads persisted rules from disk if present.
func NewEngine(persistPath string) (*Engine, error) {
	e := &Engine{
		persistPath: persistPath,
	}
	if persistPath != "" {
		if err := e.load(); err != nil {
			return nil, err
		}
	}
	return e, nil
}

// List returns a copy of all rules in evaluation order.
func (e *Engine) List() []model.MapLocalRule {
	e.mu.RLock()
	defer e.mu.RUnlock()

	out := make([]model.MapLocalRule, 0, len(e.rules))
	for _, cr := range e.rules {
		out = append(out, cr.rule)
	}
	return out
}

// GetAll is an alias for List returning all rules in evaluation order.
func (e *Engine) GetAll() []model.MapLocalRule {
	return e.List()
}

// Create validates, compiles, stores, and persists a new MapLocalRule.
func (e *Engine) Create(input model.MapLocalRule) (model.MapLocalRule, error) {
	trimmedPattern := strings.TrimSpace(input.URLPattern)
	if trimmedPattern == "" {
		return model.MapLocalRule{}, errors.New("urlPattern must not be empty")
	}
	rx := compileOptionalRegex(trimmedPattern)

	if input.ID == "" {
		input.ID = uuid.NewString()
	}
	if input.StatusCode == 0 {
		input.StatusCode = 200
	}
	if input.ResponseHeaders == nil {
		input.ResponseHeaders = map[string]string{"Content-Type": "application/json"}
	}
	input.URLPattern = trimmedPattern
	input.Method = normalizeMethod(input.Method)

	e.mu.Lock()
	e.rules = append(e.rules, compiledRule{rule: input, regex: rx})
	err := e.saveLocked()
	e.mu.Unlock()

	return input, err
}

// Update modifies an existing rule by ID.
func (e *Engine) Update(id string, input model.MapLocalRule) (model.MapLocalRule, error) {
	trimmedPattern := strings.TrimSpace(input.URLPattern)
	if trimmedPattern == "" {
		return model.MapLocalRule{}, errors.New("urlPattern must not be empty")
	}
	rx := compileOptionalRegex(trimmedPattern)

	e.mu.Lock()
	defer e.mu.Unlock()

	for i := range e.rules {
		if e.rules[i].rule.ID == id {
			input.ID = id
			if input.StatusCode == 0 {
				input.StatusCode = 200
			}
			if input.ResponseHeaders == nil {
				input.ResponseHeaders = map[string]string{"Content-Type": "application/json"}
			}
			input.URLPattern = trimmedPattern
			input.Method = normalizeMethod(input.Method)

			e.rules[i] = compiledRule{rule: input, regex: rx}
			if err := e.saveLocked(); err != nil {
				return model.MapLocalRule{}, err
			}
			return input, nil
		}
	}
	return model.MapLocalRule{}, ErrRuleNotFound
}

// Delete removes a rule by ID.
func (e *Engine) Delete(id string) error {
	e.mu.Lock()
	defer e.mu.Unlock()

	for i, existing := range e.rules {
		if existing.rule.ID == id {
			e.rules = append(e.rules[:i], e.rules[i+1:]...)
			return e.saveLocked()
		}
	}
	return ErrRuleNotFound
}

// Match returns the first enabled MapLocalRule matching the HTTP method and full URL
// using Regex matching or literal substring fallback.
func (e *Engine) Match(method, rawURL string) (*model.MapLocalRule, bool) {
	e.mu.RLock()
	defer e.mu.RUnlock()

	reqMethod := strings.ToUpper(strings.TrimSpace(method))
	for _, cr := range e.rules {
		if !cr.rule.Enabled {
			continue
		}
		if cr.rule.Method != "" && cr.rule.Method != "ANY" && cr.rule.Method != "*" && cr.rule.Method != reqMethod {
			continue
		}
		if (cr.regex != nil && cr.regex.MatchString(rawURL)) || strings.Contains(rawURL, cr.rule.URLPattern) {
			ruleCopy := cr.rule
			return &ruleCopy, true
		}
	}
	return nil, false
}

func compileOptionalRegex(pattern string) *regexp.Regexp {
	rx, err := regexp.Compile(pattern)
	if err != nil {
		return nil
	}
	return rx
}

func normalizeMethod(method string) string {
	m := strings.ToUpper(strings.TrimSpace(method))
	if m == "" || m == "*" {
		return "ANY"
	}
	return m
}

func (e *Engine) load() error {
	data, err := os.ReadFile(e.persistPath)
	if err != nil {
		if os.IsNotExist(err) {
			return nil
		}
		return err
	}
	if len(strings.TrimSpace(string(data))) == 0 {
		return nil
	}

	var stored []model.MapLocalRule
	if err := json.Unmarshal(data, &stored); err != nil {
		return err
	}

	compiled := make([]compiledRule, 0, len(stored))
	for _, r := range stored {
		if strings.TrimSpace(r.URLPattern) == "" {
			continue
		}
		r.Method = normalizeMethod(r.Method)
		compiled = append(compiled, compiledRule{
			rule:  r,
			regex: compileOptionalRegex(r.URLPattern),
		})
	}
	e.rules = compiled
	return nil
}

func (e *Engine) saveLocked() error {
	if e.persistPath == "" {
		return nil
	}
	if err := os.MkdirAll(filepath.Dir(e.persistPath), 0o755); err != nil {
		return err
	}

	out := make([]model.MapLocalRule, 0, len(e.rules))
	for _, cr := range e.rules {
		out = append(out, cr.rule)
	}
	data, err := json.MarshalIndent(out, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(e.persistPath, data, 0o644)
}
