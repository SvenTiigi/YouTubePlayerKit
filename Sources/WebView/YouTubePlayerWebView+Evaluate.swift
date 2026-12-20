import Foundation

// MARK: - YouTubePlayerWebView+evaluate

extension YouTubePlayerWebView {
    
    /// Evaluates the given JavaScript and converts the result using the supplied converter.
    /// - Parameters:
    ///   - javaScript: The JavaScript that should be evaluated.
    ///   - converter: The JavaScript response converter.
    ///   - awaitingPromise: Whether WebKit should wait for the script's returned promise.
    func evaluate<Response>(
        javaScript: YouTubePlayer.JavaScript,
        converter: YouTubePlayer.JavaScriptEvaluationResponseConverter<Response>,
        awaitingPromise: Bool = false
    ) async throws(YouTubePlayer.APIError) -> Response {
        // Verify YouTube player is available
        guard let player = self.player else {
            // Otherwise throw an error
            throw .init(
                reason: "YouTubePlayer deallocated"
            )
        }
        let documentID = self.documentID
        do {
            try Task.checkCancellation()
            if player.state.isIdle {
                try await player.waitUntilReady()
            }
            try Task.checkCancellation()
            guard self.documentID == documentID else {
                throw CancellationError()
            }
            // A video error may be recovered by cueing another source. A failed
            // document has no usable JavaScript bridge until the next load.
            if let error = player.state.error {
                switch error {
                case .setupFailed, .didFailNavigation, .didFailProvisionalNavigation,
                     .webContentProcessDidTerminate, .iFrameApiFailedToLoad:
                    throw error
                default:
                    break
                }
            }
        } catch let error as YouTubePlayer.APIError {
            throw error
        } catch {
            throw .init(
                underlyingError: error,
                reason: error is CancellationError
                    ? "JavaScript evaluation was cancelled."
                    : "The YouTube player failed to become ready."
            )
        }
        // Ignore return value if response is void
        let javaScript = Response.self is Void.Type ? javaScript.ignoreReturnValue() : javaScript
        let playerVariableName: String
        do {
            playerVariableName = String(
                decoding: try JSONEncoder().encode(player.configuration.htmlBuilder.youTubePlayerJavaScriptVariableName),
                as: UTF8.self
            )
        } catch {
            throw .init(
                underlyingError: error,
                reason: "Failed to encode the player variable name."
            )
        }
        // Initialize the JavaScript content
        let javaScriptContent = javaScript.content(
            variableNames: [
                .youTubePlayer: "window[\(playerVariableName)]"
            ]
        )
        // Log JavaScript evaluation
        player
            .logger()?
            .debug(
                """
                Evaluate JavaScript: \(javaScriptContent, privacy: .public)
                """
            )
        // Declare JavaScript response
        let javaScriptResponse: Any?
        do {
            // Try to evaluate the JavaScript
            javaScriptResponse = try await Self.javaScriptResponse { completion in
                if awaitingPromise {
                    self.callAsyncJavaScript(
                        "return \(javaScriptContent)",
                        arguments: [:],
                        in: nil,
                        in: .page
                    ) { result in
                        switch result {
                        case .success(let value):
                            completion(value, nil)
                        case .failure(let error):
                            completion(nil, error)
                        }
                    }
                } else {
                    self.evaluateJavaScript(javaScriptContent, completionHandler: completion)
                }
            }
            guard self.documentID == documentID else {
                throw CancellationError()
            }
        } catch {
            // Initialize API error
            let apiError = YouTubePlayer.APIError(
                javaScript: javaScriptContent,
                javaScriptResponse: nil,
                underlyingError: error,
                reason: (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
                    ?? error.localizedDescription
            )
            // Log error
            player
                .logger()?
                .error(
                    """
                    Evaluated JavaScript: \(javaScriptContent, privacy: .public)
                    Error: \(apiError, privacy: .public)
                    """
                )
            // Throw error
            throw apiError
        }
        player
            .logger()?
            .debug(
                """
                Evaluated JavaScript: \(javaScriptContent, privacy: .public)
                Result-Type: \(javaScriptResponse.flatMap { String(describing: Mirror(reflecting: $0).subjectType) } ?? "nil", privacy: .public)
                Result: \(String(describing: javaScriptResponse ?? "nil"), privacy: .public)
                """
            )
        do {
            // Return converted response
            return try converter(
                javaScript: javaScriptContent,
                javaScriptResponse: javaScriptResponse
            )
        } catch {
            player
                .logger()?
                .error(
                    """
                    JavaScript response conversion failed
                    JavaScript: \(javaScriptContent, privacy: .public)
                    Result: \(String(describing: javaScriptResponse ?? "nil"), privacy: .public)
                    Error: \(error, privacy: .public)
                    """
                )
            throw error
        }
    }
    
}

// MARK: - JavaScript Completion

extension YouTubePlayerWebView {

    /// Uses WebKit's callback API to handle undefined results and bound the lifetime
    /// of an evaluation even if a suspended content process never replies.
    /// - Parameters:
    ///   - timeoutNanoseconds: How long to wait for WebKit after dispatch.
    ///   - evaluate: Starts a single evaluation on the main actor.
    static func javaScriptResponse(
        timeoutNanoseconds: UInt64 = 30_000_000_000,
        evaluate: (_ completion: @escaping @MainActor @Sendable (Any?, (any Error)?) -> Void) -> Void
    ) async throws -> Any? {
        // Keep WebKit's untyped response on the main actor across the suspension.
        @MainActor
        final class Response {

            let value: Any?

            init(_ value: Any?) {
                self.value = value is NSNull ? nil : value
            }

        }
        let response: Response = try await withCheckedThrowingContinuation { continuation in
            var pending: CheckedContinuation<Response, any Error>? = continuation
            let timeout = Task { @MainActor in
                do {
                    try await Task.sleep(nanoseconds: timeoutNanoseconds)
                } catch {
                    return
                }
                let continuation = pending
                pending = nil
                continuation?.resume(throwing: URLError(.timedOut))
            }
            evaluate { value, error in
                guard let continuation = pending else {
                    return
                }
                pending = nil
                timeout.cancel()
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: Response(value))
                }
            }
        }
        return response.value
    }

}
