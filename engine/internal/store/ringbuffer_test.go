package store

import (
	"fmt"
	"sync"
	"testing"

	"github.com/company/proxycore-internal/engine/internal/model"
)

func TestRingBuffer_FIFOEvictionOver2000(t *testing.T) {
	rb := NewRingBuffer(0) // defaults to 2000
	if rb.Capacity() != DefaultMaxFlows {
		t.Fatalf("expected default capacity %d, got %d", DefaultMaxFlows, rb.Capacity())
	}

	const totalInserted = 2500
	for i := 0; i < totalInserted; i++ {
		rb.Add(model.TrafficFlow{
			ID:     fmt.Sprintf("flow-%d", i),
			Method: "GET",
			Host:   "api-staging.company.com",
			Path:   fmt.Sprintf("/v1/items/%d", i),
			URL:    fmt.Sprintf("https://api-staging.company.com/v1/items/%d", i),
			Status: 200,
		})
	}

	if rb.Len() != DefaultMaxFlows {
		t.Fatalf("expected buffer len %d after overflow, got %d", DefaultMaxFlows, rb.Len())
	}

	all := rb.GetAll()
	if len(all) != DefaultMaxFlows {
		t.Fatalf("expected GetAll() length %d, got %d", DefaultMaxFlows, len(all))
	}

	// Oldest 500 (flow-0 .. flow-499) must have been evicted in FIFO order.
	if all[0].ID != "flow-500" {
		t.Fatalf("expected oldest remaining item to be flow-500, got %s", all[0].ID)
	}
	if all[len(all)-1].ID != "flow-2499" {
		t.Fatalf("expected newest item to be flow-2499, got %s", all[len(all)-1].ID)
	}
	if _, ok := rb.GetByID("flow-499"); ok {
		t.Fatalf("expected evicted flow-499 to be absent")
	}
	if _, ok := rb.GetByID("flow-500"); !ok {
		t.Fatalf("expected flow-500 to still exist")
	}
}

func TestRingBuffer_ClearAndUpsert(t *testing.T) {
	rb := NewRingBuffer(10)
	rb.Add(model.TrafficFlow{ID: "a", Status: 200})
	rb.Add(model.TrafficFlow{ID: "b", Status: 500})

	// Upsert existing flow updates in-place without adding a duplicate.
	rb.Upsert(model.TrafficFlow{ID: "b", Status: 200, IsMocked: true})
	if rb.Len() != 2 {
		t.Fatalf("expected len 2 after upsert, got %d", rb.Len())
	}
	got, ok := rb.GetByID("b")
	if !ok || got.Status != 200 || !got.IsMocked {
		t.Fatalf("expected upserted flow b to be updated, got %+v (ok=%v)", got, ok)
	}

	rb.Clear()
	if rb.Len() != 0 {
		t.Fatalf("expected len 0 after Clear(), got %d", rb.Len())
	}
	if all := rb.GetAll(); len(all) != 0 {
		t.Fatalf("expected empty GetAll() after Clear(), got %d items", len(all))
	}
}

func TestRingBuffer_ConcurrentSafety(t *testing.T) {
	rb := NewRingBuffer(DefaultMaxFlows)
	var wg sync.WaitGroup

	for w := 0; w < 8; w++ {
		wg.Add(1)
		go func(worker int) {
			defer wg.Done()
			for i := 0; i < 400; i++ {
				rb.Add(model.TrafficFlow{
					ID:     fmt.Sprintf("w%d-%d", worker, i),
					Method: "POST",
					URL:    "https://api-staging.company.com/v1/cart/checkout",
					Status: 200,
				})
				if i%50 == 0 {
					_ = rb.GetAll()
					_ = rb.Len()
				}
			}
		}(w)
	}

	wg.Wait()
	if rb.Len() != DefaultMaxFlows {
		t.Fatalf("expected capped len %d, got %d", DefaultMaxFlows, rb.Len())
	}
}
