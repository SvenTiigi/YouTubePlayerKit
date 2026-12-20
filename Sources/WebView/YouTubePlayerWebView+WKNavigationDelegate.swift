import Foundation
import WebKit

// MARK: - YouTubePlayerWebView+WKNavigationDelegate

extension YouTubePlayerWebView: WKNavigationDelegate {
    
    /// WebView did fail provisional navigation
    /// - Parameters:
    ///   - webView: The web view.
    ///   - navigation: The navigation.
    ///   - error: The error.
    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        guard navigation == nil || navigation === self.documentNavigation else {
            return
        }
        self.eventSubject.send(
            .didFailProvisionalNavigation(error)
        )
        self.player?
            .logger()?
            .error("WKWebView did fail provisional navigation: \(error, privacy: .public)")
    }
    
    /// WebView did fail navigation.
    /// - Parameters:
    ///   - webView: The web view.
    ///   - navigation: The navigation.
    ///   - error: The error.
    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        guard navigation == nil || navigation === self.documentNavigation else {
            return
        }
        self.eventSubject.send(
            .didFailNavigation(error)
        )
        self.player?
            .logger()?
            .error("WKWebView did fail navigation: \(error, privacy: .public)")
    }
    
    /// WebView decide policy for NavigationAction
    /// - Parameters:
    ///   - webView: The WKWebView
    ///   - navigationAction: The WKNavigationAction
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        // Verify URL of request is available
        guard let url = navigationAction.request.url else {
            // Otherwise cancel navigation action
            return .cancel
        }
        // Log url
        self.player?
            .logger()?
            .debug("WKWebView navigate to \(url, privacy: .public)")
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return .allow
        }
        if let origin = self.player?.parameters.originURL,
           origin.scheme?.lowercased() == scheme,
           origin.host?.lowercased() == url.host?.lowercased(),
           origin.port == url.port {
            return .allow
        }
        if Self.isPlayerResource(url) {
            return .allow
        }
        // Open the URL asynchronously on the inherited main actor.
        Task(priority: .userInitiated) { [weak self] in
            // Verify player is available
            guard let player = self?.player else {
                // Otherwise return out of function
                return
            }
            // Open url
            await player.configuration.openURLAction(url: url, player: player)
        }
        // Cancel navigation action
        return .cancel
    }
    
    /// Invoked when the web view's web content process is terminated.
    /// - Parameter webView: The web view whose underlying web content process was terminated.
    func webViewWebContentProcessDidTerminate(
        _ webView: WKWebView
    ) {
        // Send web content process did terminate event
        self.eventSubject.send(
            .webContentProcessDidTerminate
        )
        self.player?
            .logger()?
            .error("WKWebView web content process did terminate")
    }
    
}

// MARK: - Player Resources

private extension YouTubePlayerWebView {

    /// Matches the service host separately from its path and query.
    static func isPlayerResource(
        _ url: URL
    ) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else {
            return false
        }
        switch host {
        case "www.youtube.com", "www.youtube-nocookie.com":
            return url.path.hasPrefix("/embed/")
        case "pubads.g.doubleclick.net":
            return url.path.hasPrefix("/pagead/conversion/")
        case "accounts.google.com":
            return url.path.hasPrefix("/o/oauth2/")
        case "content.googleapis.com":
            return url.path == "/static/proxy.html"
        case "tpc.googlesyndication.com":
            return url.path.hasPrefix("/sodar/") && url.path.hasSuffix(".html")
        default:
            return false
        }
    }

}
