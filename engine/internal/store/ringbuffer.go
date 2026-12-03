package store

import (
	"strings"
	"sync"

	"github.com/company/proxycore-internal/engine/internal/model"
)

const DefaultMaxFlows = 2000

// FlowFilter narrows queries against the RingBuffer.
type FlowFilter struct {
	DeviceID string
	Host     string
	Search   string
	Limit    int
}

// RingBuffer is a thread-safe fixed-capacity FIFO buffer for TrafficFlows.
type RingBuffer struct {
	mu       sync.RWMutex
	items    []model.TrafficFlow
	capacity int
	head     int
	count    int
}

// NewRingBuffer allocates a circular buffer with the given capacity (defaults to 2000).
func NewRingBuffer(capacity int) *RingBuffer {
	if capacity <= 0 {
		capacity = DefaultMaxFlows
	}
	return &RingBuffer{
		items:    make([]model.TrafficFlow, capacity),
		capacity: capacity,
	}
}

// Add inserts a flow, evicting the oldest item when full.
func (rb *RingBuffer) Add(flow model.TrafficFlow) {
	rb.mu.Lock()
	defer rb.mu.Unlock()
	rb.addLocked(flow)
}

// Upsert updates an existing flow with matching ID in-place, or appends it if absent.
func (rb *RingBuffer) Upsert(flow model.TrafficFlow) {
	rb.mu.Lock()
	defer rb.mu.Unlock()

	for i := rb.count - 1; i >= 0; i-- {
		idx := (rb.head + i) % rb.capacity
		if rb.items[idx].ID == flow.ID {
			rb.items[idx] = flow
			return
		}
	}
	rb.addLocked(flow)
}

func (rb *RingBuffer) addLocked(flow model.TrafficFlow) {
	if rb.count < rb.capacity {
		idx := (rb.head + rb.count) % rb.capacity
		rb.items[idx] = flow
		rb.count++
		return
	}

	rb.items[rb.head] = flow
	rb.head = (rb.head + 1) % rb.capacity
}

// GetAll returns all stored flows in chronological FIFO order (oldest -> newest).
func (rb *RingBuffer) GetAll() []model.TrafficFlow {
	return rb.List(FlowFilter{})
}

// List returns flows in chronological order (oldest -> newest) matching filter.
func (rb *RingBuffer) List(filter FlowFilter) []model.TrafficFlow {
	rb.mu.RLock()
	defer rb.mu.RUnlock()

	result := make([]model.TrafficFlow, 0, rb.count)
	searchLower := strings.ToLower(strings.TrimSpace(filter.Search))
	hostLower := strings.ToLower(strings.TrimSpace(filter.Host))

	for i := 0; i < rb.count; i++ {
		idx := (rb.head + i) % rb.capacity
		f := rb.items[idx]

		if filter.DeviceID != "" {
			if f.Device == nil || f.Device.ID != filter.DeviceID {
				continue
			}
		}
		if hostLower != "" && !strings.EqualFold(f.Host, hostLower) {
			continue
		}
		if searchLower != "" {
			if !strings.Contains(strings.ToLower(f.URL), searchLower) &&
				!strings.Contains(strings.ToLower(f.Method), searchLower) &&
				!strings.Contains(strings.ToLower(f.Host), searchLower) &&
				!strings.Contains(strings.ToLower(f.Path), searchLower) {
				continue
			}
		}
		result = append(result, f)
	}

	if filter.Limit > 0 && len(result) > filter.Limit {
		result = result[len(result)-filter.Limit:]
	}
	return result
}

// GetByID finds a flow by its ID.
func (rb *RingBuffer) GetByID(id string) (model.TrafficFlow, bool) {
	rb.mu.RLock()
	defer rb.mu.RUnlock()

	for i := rb.count - 1; i >= 0; i-- {
		idx := (rb.head + i) % rb.capacity
		if rb.items[idx].ID == id {
			return rb.items[idx], true
		}
	}
	return model.TrafficFlow{}, false
}

// Clear resets the buffer in O(1) while overwriting zeroed slots to release strings.
func (rb *RingBuffer) Clear() {
	rb.mu.Lock()
	defer rb.mu.Unlock()

	for i := 0; i < rb.count; i++ {
		idx := (rb.head + i) % rb.capacity
		rb.items[idx] = model.TrafficFlow{}
	}
	rb.head = 0
	rb.count = 0
}

// Len returns the current number of stored flows.
func (rb *RingBuffer) Len() int {
	rb.mu.RLock()
	defer rb.mu.RUnlock()
	return rb.count
}

// Capacity returns the maximum ring buffer capacity.
func (rb *RingBuffer) Capacity() int {
	return rb.capacity
}
