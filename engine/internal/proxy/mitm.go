package proxy

import (
	"bytes"
	"context"
	"crypto/tls"
	"fmt"
	"io"
	"log"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/company/proxycore-internal/engine/internal/model"
	"github.com/company/proxycore-internal/engine/internal/rules"
	"github.com/elazarl/goproxy"
	"github.com/google/uuid"
)

const maxCapturedBodyBytes = 1 * 1024 * 1024 // 1 MB cap per spec

// FlowPublisher receives captured MITM traffic flows.
type FlowPublisher interface {
	PublishFlow(flow model.TrafficFlow)
}

type mitmUserData struct {
	id         string
	startedAt  time.Time
	method     string
	url        string
	host       string
	path       string
	reqPayload model.FlowPayload
}

type restoredReadCloser struct {
	io.Reader
	closer io.Closer
}

func (r *restoredReadCloser) Close() error {
	if r.closer != nil {
		return r.closer.Close()
	}
	return nil
}

// MITMServer wraps the fallback elazarl/goproxy HTTP/HTTPS proxy.
type MITMServer struct {
	server   *http.Server
	certPath string
}

// NewMITMServer configures and returns the fallback MITM proxy on listenAddr (e.g., "0.0.0.0:8888").
func NewMITMServer(listenAddr string, caCert tls.Certificate, certPath string, ruleEngine *rules.Engine, publisher FlowPublisher) *MITMServer {
	goproxy.GoproxyCa = caCert
	goproxy.OkConnect = &goproxy.ConnectAction{Action: goproxy.ConnectAccept, TLSConfig: goproxy.TLSConfigFromCA(&caCert)}
	goproxy.MitmConnect = &goproxy.ConnectAction{Action: goproxy.ConnectMitm, TLSConfig: goproxy.TLSConfigFromCA(&caCert)}
	goproxy.HTTPMitmConnect = &goproxy.ConnectAction{Action: goproxy.ConnectHTTPMitm, TLSConfig: goproxy.TLSConfigFromCA(&caCert)}
	goproxy.RejectConnect = &goproxy.ConnectAction{Action: goproxy.ConnectReject, TLSConfig: goproxy.TLSConfigFromCA(&caCert)}

	proxy := goproxy.NewProxyHttpServer()
	proxy.Verbose = false
	proxy.OnRequest().HandleConnect(goproxy.AlwaysMitm)

	proxy.OnRequest().DoFunc(func(req *http.Request, ctx *goproxy.ProxyCtx) (*http.Request, *http.Response) {
		rawURL := fullRequestURL(req)
		reqBytes, reqTruncated, reqErr := readAndRestoreBody(&req.Body)
		if reqErr != nil {
			log.Printf("[MITM] Warning reading request body for %s: %v", rawURL, reqErr)
		}

		reqContentType := req.Header.Get("Content-Type")
		reqHeaders := flattenHeaders(req.Header)
		ud := &mitmUserData{
			id:        uuid.NewString(),
			startedAt: time.Now(),
			method:    req.Method,
			url:       rawURL,
			host:      req.Host,
			path:      req.URL.RequestURI(),
			reqPayload: model.FlowPayload{
				Headers:     reqHeaders,
				Body:        sanitizeCapturedBody(reqBytes, reqContentType, reqTruncated),
				ContentType: reqContentType,
				SizeBytes:   len(reqBytes),
			},
		}
		ctx.UserData = ud

		// Evaluate Map Local rules in RAM before hitting upstream.
		if ruleEngine != nil {
			if rule, matched := ruleEngine.Match(req.Method, rawURL); matched && rule != nil {
				if rule.DelayMs > 0 {
					time.Sleep(time.Duration(rule.DelayMs) * time.Millisecond)
				}
				resp := buildMockResponse(req, *rule)
				if publisher != nil {
					resBytes := []byte(rule.ResponseBody)
					resTruncated := len(resBytes) > maxCapturedBodyBytes
					capturedRes := resBytes
					if resTruncated {
						capturedRes = resBytes[:maxCapturedBodyBytes]
					}
					resHeaders := make(map[string]string, len(rule.ResponseHeaders))
					for k, v := range rule.ResponseHeaders {
						resHeaders[k] = v
					}
					resCT := resHeaders["Content-Type"]
					ruleID := rule.ID
					publisher.PublishFlow(model.TrafficFlow{
						ID:         ud.id,
						Source:     "mitm",
						Device:     nil,
						Timestamp:  ud.startedAt.UnixMilli(),
						Method:     ud.method,
						URL:        ud.url,
						Host:       ud.host,
						Path:       ud.path,
						Status:     rule.StatusCode,
						DurationMs: time.Since(ud.startedAt).Milliseconds(),
						Request:    ud.reqPayload,
						Response: model.FlowPayload{
							Headers:     resHeaders,
							Body:        sanitizeCapturedBody(capturedRes, resCT, resTruncated),
							ContentType: resCT,
							SizeBytes:   len(resBytes),
						},
						IsMocked:   true,
						MockRuleID: &ruleID,
					})
				}
				return req, resp
			}
		}

		return req, nil
	})

	proxy.OnResponse().DoFunc(func(resp *http.Response, ctx *goproxy.ProxyCtx) *http.Response {
		ud, ok := ctx.UserData.(*mitmUserData)
		if !ok || ud == nil {
			return resp
		}

		if resp == nil {
			errBody := "upstream request failed"
			if ctx.Error != nil {
				errBody = ctx.Error.Error()
			}
			if publisher != nil {
				publisher.PublishFlow(model.TrafficFlow{
					ID:         ud.id,
					Source:     "mitm",
					Device:     nil,
					Timestamp:  ud.startedAt.UnixMilli(),
					Method:     ud.method,
					URL:        ud.url,
					Host:       ud.host,
					Path:       ud.path,
					Status:     0,
					DurationMs: time.Since(ud.startedAt).Milliseconds(),
					Request:    ud.reqPayload,
					Response: model.FlowPayload{
						Headers:     map[string]string{},
						Body:        errBody,
						ContentType: "text/plain",
						SizeBytes:   len(errBody),
					},
					IsMocked:   false,
					MockRuleID: nil,
				})
			}
			return nil
		}

		// Skip re-recording already mocked responses.
		if resp.Header.Get("X-ProxyCore-Mocked") == "true" {
			return resp
		}

		resBytes, resTruncated, _ := readAndRestoreBody(&resp.Body)
		resHeaders := flattenHeaders(resp.Header)
		resCT := resp.Header.Get("Content-Type")

		if publisher != nil {
			publisher.PublishFlow(model.TrafficFlow{
				ID:         ud.id,
				Source:     "mitm",
				Device:     nil,
				Timestamp:  ud.startedAt.UnixMilli(),
				Method:     ud.method,
				URL:        ud.url,
				Host:       ud.host,
				Path:       ud.path,
				Status:     resp.StatusCode,
				DurationMs: time.Since(ud.startedAt).Milliseconds(),
				Request:    ud.reqPayload,
				Response: model.FlowPayload{
					Headers:     resHeaders,
					Body:        sanitizeCapturedBody(resBytes, resCT, resTruncated),
					ContentType: resCT,
					SizeBytes:   len(resBytes),
				},
				IsMocked:   false,
				MockRuleID: nil,
			})
		}

		return resp
	})

	return &MITMServer{
		server: &http.Server{
			Addr:    listenAddr,
			Handler: proxy,
		},
		certPath: certPath,
	}
}

// Start runs the MITM HTTP server asynchronously.
func (m *MITMServer) Start() error {
	log.Printf("[MITM] Fallback proxy listening on %s (Root CA: %s)", m.server.Addr, m.certPath)
	go func() {
		if err := m.server.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Printf("[MITM] Server error: %v", err)
		}
	}()
	return nil
}

// Stop gracefully shuts down the MITM server.
func (m *MITMServer) Stop(ctx context.Context) error {
	if m == nil || m.server == nil {
		return nil
	}
	return m.server.Shutdown(ctx)
}

func buildMockResponse(req *http.Request, rule model.MapLocalRule) *http.Response {
	bodyBytes := []byte(rule.ResponseBody)
	resp := goproxy.NewResponse(req, rule.ResponseHeaders["Content-Type"], rule.StatusCode, rule.ResponseBody)
	for k, v := range rule.ResponseHeaders {
		resp.Header.Set(k, v)
	}
	resp.Header.Set("X-ProxyCore-Mocked", "true")
	resp.Header.Set("X-ProxyCore-Rule-Id", rule.ID)
	resp.ContentLength = int64(len(bodyBytes))
	return resp
}

func fullRequestURL(req *http.Request) string {
	if req.URL.Scheme != "" {
		return req.URL.String()
	}
	scheme := "http"
	if req.TLS != nil {
		scheme = "https"
	}
	return fmt.Sprintf("%s://%s%s", scheme, req.Host, req.URL.RequestURI())
}

func flattenHeaders(h http.Header) map[string]string {
	out := make(map[string]string, len(h))
	for k, vals := range h {
		out[k] = strings.Join(vals, ", ")
	}
	return out
}

// readAndRestoreBody reads up to maxCapturedBodyBytes+1 for inspection while keeping
// the full unread stream intact for downstream consumers when payload > 1MB.
func readAndRestoreBody(body *io.ReadCloser) ([]byte, bool, error) {
	if body == nil || *body == nil {
		return nil, false, nil
	}
	orig := *body
	data, err := io.ReadAll(io.LimitReader(orig, maxCapturedBodyBytes+1))
	if len(data) > maxCapturedBodyBytes {
		*body = &restoredReadCloser{
			Reader: io.MultiReader(bytes.NewReader(data), orig),
			closer: orig,
		}
		return data[:maxCapturedBodyBytes], true, err
	}
	_ = orig.Close()
	*body = io.NopCloser(bytes.NewReader(data))
	return data, false, err
}

func sanitizeCapturedBody(raw []byte, contentType string, truncated bool) string {
	if len(raw) == 0 {
		return ""
	}
	if isBinaryContentType(contentType) {
		return fmt.Sprintf("[binary payload omitted: %d bytes]", len(raw))
	}
	if !truncated {
		if !utf8.Valid(raw) {
			return fmt.Sprintf("[binary payload omitted: %d bytes]", len(raw))
		}
		return string(raw)
	}

	// Walk back 0..3 bytes to avoid splitting a multi-byte UTF-8 sequence at 1MB.
	for trim := 0; trim <= 3 && trim < len(raw); trim++ {
		candidate := raw[:len(raw)-trim]
		if utf8.Valid(candidate) {
			return string(candidate) + "\n...[truncated at 1MB]"
		}
	}
	return fmt.Sprintf("[binary payload omitted: %d bytes]", len(raw))
}

func isBinaryContentType(ct string) bool {
	lower := strings.ToLower(ct)
	for _, prefix := range []string{"image/", "video/", "audio/", "font/", "application/octet-stream", "application/zip", "application/pdf"} {
		if strings.Contains(lower, prefix) {
			return true
		}
	}
	return false
}
