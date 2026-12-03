package proxy

import (
	"bytes"
	"io"
	"strings"
	"testing"
)

func TestReadAndRestoreBody_PreservesFullStreamOver1MB(t *testing.T) {
	totalSize := maxCapturedBodyBytes + 512*1024 // 1.5 MB
	payload := bytes.Repeat([]byte("A"), totalSize)
	rc := io.NopCloser(bytes.NewReader(payload))

	captured, truncated, err := readAndRestoreBody(&rc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if !truncated {
		t.Fatalf("expected truncated=true for 1.5MB payload")
	}
	if len(captured) != maxCapturedBodyBytes {
		t.Fatalf("expected captured len %d, got %d", maxCapturedBodyBytes, len(captured))
	}

	// Downstream consumer must still read the complete 1.5 MB stream intact.
	downstream, err := io.ReadAll(rc)
	_ = rc.Close()
	if err != nil {
		t.Fatalf("downstream read failed: %v", err)
	}
	if len(downstream) != totalSize {
		t.Fatalf("expected downstream total %d bytes, got %d bytes", totalSize, len(downstream))
	}
	if !bytes.Equal(downstream, payload) {
		t.Fatalf("downstream payload bytes differ from original")
	}
}

func TestSanitizeCapturedBody(t *testing.T) {
	if got := sanitizeCapturedBody([]byte(`{"ok":true}`), "application/json", false); got != `{"ok":true}` {
		t.Fatalf("unexpected utf8 result: %q", got)
	}

	big := bytes.Repeat([]byte("B"), maxCapturedBodyBytes)
	if got := sanitizeCapturedBody(big, "application/json", true); !strings.HasSuffix(got, "\n...[truncated at 1MB]") {
		t.Fatalf("expected truncation suffix, got len=%d", len(got))
	}

	if got := sanitizeCapturedBody([]byte{0x89, 0x50, 0x4E, 0x47}, "image/png", false); got != "[binary payload omitted: 4 bytes]" {
		t.Fatalf("unexpected binary mime result: %q", got)
	}

	if got := sanitizeCapturedBody([]byte{0xff, 0xfe, 0x00}, "text/plain", false); got != "[binary payload omitted: 3 bytes]" {
		t.Fatalf("unexpected invalid utf8 result: %q", got)
	}
}
