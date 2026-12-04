import Foundation

/// URLProtocol subclass that intercepts URLSession requests, evaluates Map Local rules in RAM,
/// and forwards real requests through an isolated URLSession with loop prevention.
public final class ProxyCoreURLProtocol: URLProtocol, @unchecked Sendable {
    private static let handledHeaderKey = "X-ProxyCore-Handled"

    private let stateLock = NSLock()
    private var dataTask: URLSessionDataTask?
    private var forwardedRequest: URLRequest?
    private var requestBodyBytes = Data()
    private var receivedData = Data()
    private var httpResponse: HTTPURLResponse?
    private var startedAtDate = Date()
    private var isStopped = false

    private static let passthroughDelegate = PassthroughSessionDelegate()

    private static let passthroughSession: URLSession = {
        let config = SessionConfigurationInjector.makeInternalConfiguration()
        let queue = OperationQueue()
        queue.name = "com.proxycore.passthrough.delegate"
        queue.maxConcurrentOperationCount = OperationQueue.defaultMaxConcurrentOperationCount
        return URLSession(configuration: config, delegate: passthroughDelegate, delegateQueue: queue)
    }()

    public override class func canInit(with request: URLRequest) -> Bool {
        // Registered / injected configurations stay in place after `stop()`; pass everything through then.
        guard ProxyCore.shared.isInterceptionActive else {
            return false
        }
        guard let scheme = request.url?.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return false
        }
        // Never intercept WebSocket / protocol upgrades.
        if request.value(forHTTPHeaderField: "Upgrade") != nil {
            return false
        }
        if URLProtocol.property(forKey: handledHeaderKey, in: request) != nil {
            return false
        }
        return true
    }

    public override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }

    public override func startLoading() {
        let mutableReq = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest
            ?? NSMutableURLRequest(url: request.url!)
        URLProtocol.setProperty(true, forKey: Self.handledHeaderKey, in: mutableReq)

        // CFNetwork converts `httpBody` to `httpBodyStream` before invoking URLProtocol.
        // Materialize the stream back into `httpBody` prior to forwarding so `URLSession.dataTask`
        // can transmit the request body without hanging for Content-Length bytes.
        let materializedBody = Self.extractFullRequestBody(from: mutableReq)
        if mutableReq.httpBody == nil && mutableReq.httpBodyStream != nil {
            mutableReq.httpBody = materializedBody
        }

        let finalRequest = mutableReq as URLRequest
        let rawURL = finalRequest.url?.absoluteString ?? ""
        let method = finalRequest.httpMethod ?? "GET"

        stateLock.withLock {
            self.startedAtDate = Date()
            self.isStopped = false
            self.forwardedRequest = finalRequest
            self.requestBodyBytes = materializedBody
            self.receivedData = Data()
            self.httpResponse = nil
        }

        // 1. Check in-RAM Map Local rules before hitting the network.
        if let rule = ProxyCore.shared.matchRule(method: method, url: rawURL) {
            executeMockRule(rule, for: finalRequest, requestBodyBytes: materializedBody)
            return
        }

        // 2. Execute live network request via isolated streaming URLSession.
        let task = Self.passthroughSession.dataTask(with: finalRequest)
        let shouldResume = stateLock.withLock { () -> Bool in
            guard !self.isStopped else { return false }
            self.dataTask = task
            Self.passthroughDelegate.register(self, for: task.taskIdentifier)
            return true
        }
        if shouldResume {
            task.resume()
        } else {
            Self.passthroughDelegate.unregister(taskIdentifier: task.taskIdentifier)
            task.cancel()
        }
    }

    public override func stopLoading() {
        let task = stateLock.withLock { () -> URLSessionDataTask? in
            self.isStopped = true
            let currentTask = self.dataTask
            self.dataTask = nil
            return currentTask
        }
        if let task {
            Self.passthroughDelegate.unregister(taskIdentifier: task.taskIdentifier)
            task.cancel()
        }
    }

    // MARK: - Streaming Delegate Callbacks

    fileprivate func handleResponse(_ response: URLResponse) {
        let active = stateLock.withLock { () -> Bool in
            guard !self.isStopped else { return false }
            self.httpResponse = response as? HTTPURLResponse
            return true
        }
        guard active else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }

    fileprivate func handleData(_ data: Data) {
        let active = stateLock.withLock { () -> Bool in
            guard !self.isStopped else { return false }
            let captureCap = BodySanitizer.maxBodyBytes + 1
            let remaining = max(0, captureCap - self.receivedData.count)
            if remaining > 0 {
                self.receivedData.append(data.prefix(remaining))
            }
            return true
        }
        guard active else { return }
        client?.urlProtocol(self, didLoad: data)
    }

    fileprivate func handleCompletion(error: Error?, finalTaskRequest: URLRequest? = nil) {
        let snapshot = stateLock.withLock { () -> (URLRequest, Data, HTTPURLResponse?, Data, Date)? in
            guard !self.isStopped else { return nil }
            self.isStopped = true
            self.dataTask = nil
            guard let req = self.forwardedRequest else { return nil }
            return (req, self.requestBodyBytes, self.httpResponse, self.receivedData, self.startedAtDate)
        }
        guard let (req, reqBytes, response, responseData, startedAt) = snapshot else { return }

        emitCapturedFlow(
            request: req,
            finalTaskRequest: finalTaskRequest,
            requestBodyBytes: reqBytes,
            response: response,
            responseData: responseData,
            error: error,
            rule: nil,
            startedAt: startedAt
        )

        if let error {
            client?.urlProtocol(self, didFailWithError: error)
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    // MARK: - Helpers

    private func executeMockRule(_ rule: MapLocalRule, for req: URLRequest, requestBodyBytes: Data) {
        let delaySeconds = Double(max(0, rule.delayMs)) / 1000.0
        let startedAt = stateLock.withLock { startedAtDate }
        let deliver: @Sendable () -> Void = { [weak self] in
            guard let self, let url = req.url else { return }
            let stillActive = self.stateLock.withLock { () -> Bool in
                guard !self.isStopped else { return false }
                self.isStopped = true
                return true
            }
            guard stillActive else { return }

            let bodyData = Data(rule.responseBody.utf8)
            var headers = rule.responseHeaders
            headers["X-ProxyCore-Mocked"] = "true"
            headers["X-ProxyCore-Rule-Id"] = rule.id

            let mockResponse = HTTPURLResponse(
                url: url,
                statusCode: rule.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!

            self.emitCapturedFlow(
                request: req,
                finalTaskRequest: nil,
                requestBodyBytes: requestBodyBytes,
                response: mockResponse,
                responseData: bodyData,
                error: nil,
                rule: rule,
                startedAt: startedAt
            )

            self.client?.urlProtocol(self, didReceive: mockResponse, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: bodyData)
            self.client?.urlProtocolDidFinishLoading(self)
        }

        if delaySeconds > 0 {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delaySeconds, execute: deliver)
        } else {
            deliver()
        }
    }

    private func emitCapturedFlow(
        request: URLRequest,
        finalTaskRequest: URLRequest?,
        requestBodyBytes: Data,
        response: HTTPURLResponse?,
        responseData: Data,
        error: Error?,
        rule: MapLocalRule?,
        startedAt: Date
    ) {
        let policy = ProxyCore.shared.redactionPolicy
        let rawURL = Redactor.redactURL(request.url?.absoluteString ?? "", policy: policy)
        let urlObj = URL(string: rawURL) ?? request.url
        let host = urlObj?.host ?? ""
        let pathOnly = urlObj?.path.isEmpty == false ? urlObj!.path : "/"
        let pathWithQuery = urlObj?.query.map { "\(pathOnly)?\($0)" } ?? pathOnly

        let mergedReqHeaders = Self.mergeRequestHeaders(
            explicit: request.allHTTPHeaderFields ?? [:],
            fallback: finalTaskRequest?.allHTTPHeaderFields ?? [:],
            url: request.url
        )
        let reqHeaders = Redactor.redactHeaders(mergedReqHeaders, policy: policy)
        let reqContentType = headerValue("Content-Type", in: reqHeaders)
        let reqBody = Redactor.redactBody(
            BodySanitizer.sanitize(data: requestBodyBytes, contentType: reqContentType),
            contentType: reqContentType,
            policy: policy
        )

        var rawResHeaders: [String: String] = [:]
        response?.allHeaderFields.forEach { key, val in
            let name = String(describing: key)
            let value = String(describing: val)
            rawResHeaders[name] = name.caseInsensitiveCompare("Set-Cookie") == .orderedSame
                ? SetCookieSplitter.normalize(value)
                : value
        }
        let resHeaders = Redactor.redactHeaders(rawResHeaders, policy: policy)
        let resContentType = headerValue("Content-Type", in: resHeaders)
        let resBody = error != nil && responseData.isEmpty
            ? error!.localizedDescription
            : Redactor.redactBody(
                BodySanitizer.sanitize(data: responseData, contentType: resContentType),
                contentType: resContentType,
                policy: policy
            )

        let startedMs = Int64(startedAt.timeIntervalSince1970 * 1000)
        let durationMs = Int64(max(0, Date().timeIntervalSince(startedAt) * 1000))

        let flow = TrafficFlow(
            source: "ios-sdk",
            device: ProxyCore.shared.deviceInfo,
            timestamp: startedMs,
            method: request.httpMethod ?? "GET",
            url: rawURL,
            host: host,
            path: pathWithQuery,
            status: response?.statusCode ?? 0,
            durationMs: durationMs,
            request: FlowPayload(
                headers: reqHeaders,
                body: reqBody,
                contentType: reqContentType,
                sizeBytes: requestBodyBytes.count
            ),
            response: FlowPayload(
                headers: resHeaders,
                body: resBody,
                contentType: resContentType,
                sizeBytes: responseData.count
            ),
            isMocked: rule != nil,
            mockRuleId: rule?.id
        )

        ProxyCore.shared.recordFlow(flow)
    }

    private func headerValue(_ name: String, in headers: [String: String]) -> String {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
    }

    private static func mergeRequestHeaders(
        explicit: [String: String],
        fallback: [String: String],
        url: URL?
    ) -> [String: String] {
        var merged = fallback
        for (key, value) in explicit {
            if let existingKey = merged.keys.first(where: { $0.caseInsensitiveCompare(key) == .orderedSame }) {
                merged.removeValue(forKey: existingKey)
            }
            merged[key] = value
        }
        let hasCookie = merged.keys.contains { $0.caseInsensitiveCompare("Cookie") == .orderedSame }
        if !hasCookie,
           let url,
           let cookies = HTTPCookieStorage.shared.cookies(for: url),
           !cookies.isEmpty,
           let cookieValue = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"],
           !cookieValue.isEmpty {
            merged["Cookie"] = cookieValue
        }
        return merged
    }

    private static func extractFullRequestBody(from request: NSMutableURLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        return drainBodyStream(stream)
    }

    private static func drainBodyStream(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 16 * 1024
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while true {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

private final class PassthroughSessionDelegate: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var handlers: [Int: ProxyCoreURLProtocol] = [:]

    func register(_ handler: ProxyCoreURLProtocol, for taskIdentifier: Int) {
        lock.withLock {
            handlers[taskIdentifier] = handler
        }
    }

    @discardableResult
    func unregister(taskIdentifier: Int) -> ProxyCoreURLProtocol? {
        lock.withLock {
            handlers.removeValue(forKey: taskIdentifier)
        }
    }

    private func handler(for taskIdentifier: Int) -> ProxyCoreURLProtocol? {
        lock.withLock {
            handlers[taskIdentifier]
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        handler(for: dataTask.taskIdentifier)?.handleResponse(response)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handler(for: dataTask.taskIdentifier)?.handleData(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let removed = unregister(taskIdentifier: task.taskIdentifier)
        removed?.handleCompletion(error: error, finalTaskRequest: task.currentRequest)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(request)
    }
}
