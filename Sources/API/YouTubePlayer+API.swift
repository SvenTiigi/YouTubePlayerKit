import Combine
import Foundation
import OSLog

// MARK: - Event Publisher

public extension YouTubePlayer {
    
    /// A Publisher that emits a received ``YouTubePlayer/Event``
    var eventPublisher: some Publisher<Event, Never> {
        self.webView
            .eventSubject
            .compactMap(\.playerEvent)
            .receive(on: DispatchQueue.main)
    }
    
}

// MARK: - Evaluate

public extension YouTubePlayer {
    
    /// Evaluates the JavaScript and converts its response.
    /// - Note: Waits up to 30 seconds for readiness and another 30 seconds for a WebKit reply. Cancellation is checked before dispatch. JavaScript already dispatched to WebKit may finish.
    /// - Parameters:
    ///   - javaScript: The JavaScript to evaluate.
    ///   - converter: The response converter.
    func evaluate<Response>(
        javaScript: JavaScript,
        converter: JavaScriptEvaluationResponseConverter<Response>
    ) async throws(APIError) -> Response {
        try await self.webView.evaluate(
            javaScript: javaScript,
            converter: converter
        )
    }
    
    /// Evaluates the JavaScript.
    /// - Parameter javaScript: The JavaScript to evaluate.
    func evaluate(
        javaScript: JavaScript
    ) async throws(APIError) {
        try await self.evaluate(
            javaScript: javaScript,
            converter: .void
        )
    }
    
}

// MARK: - Reload

public extension YouTubePlayer {
    
    /// Reloads the YouTube player.
    /// - Note: Once destruction is dispatched, the document is replaced even if the task is cancelled.
    /// - Throws: A setup, player, cancellation, or readiness timeout error.
    /// - Important: Waits up to 30 seconds for the replacement document to become ready.
    func reload() async throws(Swift.Error) {
        try Task.checkCancellation()
        if let webView = self.loadedWebView {
            let documentID = webView.documentID
            if !self.state.isIdle {
                try? await self.evaluate(
                    javaScript: .youTubePlayer(functionName: "destroy")
                )
            }
            // Another reload or parameter update may have replaced the document during destroy.
            if webView.documentID == documentID {
                try webView.load()
            }
        } else {
            _ = self.webView
        }
        try await self.waitUntilReady()
    }
    
}

// MARK: - Logger

public extension YouTubePlayer {
    
    /// Returns a new logger instance if logging is enabled via ``YouTubePlayer/isLoggingEnabled``
    func logger() -> Logger? {
        guard self.isLoggingEnabled else {
            return nil
        }
        return .init(
            subsystem: "YouTubePlayer",
            category: .init(describing: self.id)
        )
    }
    
}
