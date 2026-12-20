import Combine
import Foundation

// MARK: - YouTubePlayer

/// A YouTube player that provides a native interface to the [YouTube iFrame Player API](https://developers.google.com/youtube/iframe_api_reference).
///
/// Enables embedding and controlling YouTube videos in your app, including playback controls,
/// playlist management, and video information retrieval.
///
/// - Important: The following limitations apply:
/// Audio background playback is not supported,
/// Simultaneous playback of multiple YouTube players is not supported,
/// Controlling playback of 360° videos is not supported.
/// - SeeAlso: [YouTubePlayerKit on GitHub](https://github.com/SvenTiigi/YouTubePlayerKit?tab=readme-ov-file)
@MainActor
public final class YouTubePlayer: ObservableObject {
    
    // MARK: Properties
    
    /// The source.
    public internal(set) var source: Source? {
        didSet {
            // Verify that the source has changed.
            guard self.source != oldValue else {
                // Otherwise return out of function
                return
            }
            // Send object will change
            self.objectWillChange.send()
        }
    }
    
    /// The parameters.
    /// - Important: Updating this property will result in a reload of YouTube player.
    public var parameters: Parameters {
        didSet {
            // Verify that the parameters have changed.
            guard self.parameters != oldValue else {
                // Otherwise return out of function
                return
            }
            // Send object will change
            self.objectWillChange.send()
            // Reload the web view to apply the new parameters
            try? self.loadedWebView?.load()
        }
    }
    
    /// The configuration.
    public let configuration: Configuration
    
    /// A Boolean value that determines whether logging is enabled.
    public var isLoggingEnabled: Bool {
        didSet {
            // Send object will change
            self.objectWillChange.send()
        }
    }
    
    /// The state subject.
    private(set) lazy var stateSubject = CurrentValueSubject<State, Never>(.idle)
    
    /// The playback state subject.
    private(set) lazy var playbackStateSubject = CurrentValueSubject<PlaybackState?, Never>(nil)
    
    /// The web view, if a document has been requested.
    private(set) var loadedWebView: YouTubePlayerWebView?

    /// Installs the bridge before loading so synchronous setup errors can be observed safely.
    var webView: YouTubePlayerWebView {
        if let loadedWebView = self.loadedWebView {
            return loadedWebView
        }
        let webView = YouTubePlayerWebView(player: self)
        self.loadedWebView = webView
        self.webViewEventSubscription = webView
            .eventSubject
            .sink { [weak self] event in
                self?.handle(
                    webViewEvent: event
                )
            }
        try? webView.load()
        return webView
    }
    
    /// The YouTubePlayer WebView Event Subscription
    private var webViewEventSubscription: AnyCancellable?
    
    // MARK: Initializer
    
    /// Creates a new instance of ``YouTubePlayer``
    /// - Parameters:
    ///   - source: The source. Default value `nil`
    ///   - parameters: The parameters. Default value `.init()`
    ///   - configuration: The configuration. Default value `.init()`
    ///   - isLoggingEnabled: A Boolean value that determines whether logging is enabled. Default value `false`
    nonisolated public init(
        source: Source? = nil,
        parameters: Parameters = .init(),
        configuration: Configuration = .init(),
        isLoggingEnabled: Bool = false
    ) {
        self.source = source
        self.parameters = parameters
        self.configuration = configuration
        self.isLoggingEnabled = isLoggingEnabled
    }
    
}

// MARK: - Convenience Initializers

public extension YouTubePlayer {
    
    /// Creates a new instance of ``YouTubePlayer`` from a URL
    /// - Parameters:
    ///   - url: The URL.
    nonisolated convenience init(
        url: URL
    ) {
        self.init(
            source: .init(url: url),
            parameters: .init(url: url) ?? .init(),
            configuration: .init(url: url) ?? .init()
        )
    }
    
    /// Creates a new instance of ``YouTubePlayer`` from a URL string.
    /// - Parameters:
    ///   - urlString: The URL string.
    nonisolated convenience init(
        urlString: String
    ) {
        self.init(
            source: .init(urlString: urlString),
            parameters: .init(urlString: urlString) ?? .init(),
            configuration: .init(urlString: urlString) ?? .init()
        )
    }
    
}

// MARK: - ExpressibleByStringLiteral

extension YouTubePlayer: ExpressibleByStringLiteral {
    
    /// Creates a new instance of ``YouTubePlayer``
    /// - Parameter urlString: The url string.
    nonisolated public convenience init(
        stringLiteral urlString: String
    ) {
        self.init(
            urlString: urlString
        )
    }
    
}

// MARK: - Decodable

extension YouTubePlayer: Decodable {
    
    /// The coding keys.
    private enum CodingKeys: CodingKey {
        case source
        case parameters
        case configuration
        case isLoggingEnabled
    }
    
    /// Creates a new instance of ``YouTubePlayer``
    /// - Parameter decoder: The decoder.
    nonisolated public convenience init(
        from decoder: Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            source: container.decodeIfPresent(Source.self, forKey: .source),
            parameters: container.decodeIfPresent(Parameters.self, forKey: .parameters) ?? .init(),
            configuration: container.decodeIfPresent(Configuration.self, forKey: .configuration) ?? .init(),
            isLoggingEnabled: container.decodeIfPresent(Bool.self, forKey: .isLoggingEnabled) ?? false
        )
    }
    
}

// MARK: - Identifiable

extension YouTubePlayer: Identifiable {
    
    /// The stable identity of the entity associated with this instance.
    nonisolated public var id: ObjectIdentifier {
        .init(self)
    }
    
}

// MARK: - Equatable

extension YouTubePlayer: Equatable {

    /// Returns a Boolean value indicating whether two values are equal.
    /// - Parameters:
    ///   - lhs: A value to compare.
    ///   - rhs: Another value to compare.
    nonisolated public static func == (
        lhs: YouTubePlayer,
        rhs: YouTubePlayer
    ) -> Bool {
        lhs === rhs
    }

}

// MARK: - Hashable

extension YouTubePlayer: Hashable {
    
    /// Hashes the essential components of this value by feeding them into the given hasher.
    /// - Parameter hasher: The hasher to use when combining the components of this instance.
    nonisolated public func hash(
        into hasher: inout Hasher
    ) {
        hasher.combine(self.id)
    }
    
}

// MARK: - State Observation

extension YouTubePlayer {

    /// Updates readiness and invalidates views before the state changes.
    /// - Parameter state: The new player state.
    func update(
        state: State
    ) {
        let previousState = self.state
        guard previousState != state else {
            return
        }
        let documentID = self.loadedWebView?.documentID
        self.objectWillChange.send()
        // Observers can synchronously reload or publish a newer state.
        guard self.loadedWebView?.documentID == documentID, self.state == previousState else {
            return
        }
        self.stateSubject.send(state)
    }

    /// Updates playback and invalidates views before the state changes.
    /// - Parameter playbackState: The new playback state, or nil for a new document.
    func update(
        playbackState: PlaybackState?
    ) {
        let previousState = self.playbackState
        guard previousState != playbackState else {
            return
        }
        let documentID = self.loadedWebView?.documentID
        self.objectWillChange.send()
        // Observers can synchronously reload or publish a newer state.
        guard self.loadedWebView?.documentID == documentID, self.playbackState == previousState else {
            return
        }
        self.playbackStateSubject.send(playbackState)
    }

}

// MARK: - Readiness

extension YouTubePlayer {

    /// Waits for the current document to become ready, propagating failure, timeout, and cancellation.
    /// - Parameter timeout: The maximum readiness wait. Default value 30 seconds.
    /// - Throws: The player error, a cancellation error, or an API error if readiness times out.
    func waitUntilReady(
        timeout: DispatchQueue.SchedulerTimeType.Stride = .seconds(30)
    ) async throws {
        try Task.checkCancellation()
        let states = self.stateSubject
            .filter { !$0.isIdle }
            .first()
            .setFailureType(to: Swift.Error.self)
            .timeout(
                timeout,
                scheduler: DispatchQueue.main,
                customError: {
                    APIError(
                        underlyingError: URLError(.timedOut),
                        reason: "Timed out waiting for the YouTube player to become ready."
                    )
                }
            )
        for try await state in states.values {
            try Task.checkCancellation()
            switch state {
            case .idle:
                continue
            case .ready:
                return
            case .error(let error):
                throw error
            }
        }
        try Task.checkCancellation()
        throw APIError(
            reason: "Player state observation ended before the player became ready."
        )
    }

}

// MARK: - Handle Event

private extension YouTubePlayer {
    
    /// Handles a `YoutubePlayerWebView.Event`
    /// - Parameter webViewEvent: The web view event to handle.
    func handle(
        webViewEvent: YouTubePlayerWebView.Event
    ) {
        switch webViewEvent {
        case .receivedPlayerEvent(let playerEvent):
            // Handle player event
            self.handle(
                playerEvent: playerEvent
            )
        case .didFailProvisionalNavigation(let error):
            // Send did fail provisional navigation error
            self.update(
                state: .error(.didFailProvisionalNavigation(error))
            )
        case .didFailNavigation(let error):
            // Send did fail navigation error
            self.update(
                state: .error(.didFailNavigation(error))
            )
        case .webContentProcessDidTerminate:
            // Send web content process did terminate error
            self.update(
                state: .error(.webContentProcessDidTerminate)
            )
        }
    }
    
    /// Handles an incoming ``YouTubePlayer/Event``
    /// - Parameter event: The event to handle.
    func handle(
        playerEvent: Event
    ) {
        // Switch on event name
        switch playerEvent.name {
        case .iFrameApiFailedToLoad, .connectionIssue:
            // Send error state
            self.update(state: .error(.iFrameApiFailedToLoad))
        case .error:
            // Send error state
            playerEvent
                .data?
                .value(as: Int.self)
                .flatMap(YouTubePlayer.Error.init)
                .map { self.update(state: .error($0)) }
        case .ready:
            // Send ready state
            self.update(state: .ready)
        case .stateChange:
            // Verify YouTubePlayer PlaybackState is available
            guard let playbackState = playerEvent
                .data?
                .value(as: Int.self)
                .flatMap(PlaybackState.init(value:)) else {
                // Otherwise return out of function
                return
            }
            let documentID = self.loadedWebView?.documentID
            // Check if playback state is not equal to unstarted which mostly is an error
            // and the state is currently set to error
            if playbackState != .unstarted, case .error = self.state {
                // Send ready state as the player has recovered from an error
                self.update(state: .ready)
            }
            guard self.loadedWebView?.documentID == documentID else {
                return
            }
            self.update(playbackState: playbackState)
        case .reloadRequired:
            // Replacing a failed document must not retain an offline player awaiting onReady.
            let documentID = self.loadedWebView?.documentID
            Task { [weak self] in
                guard let webView = self?.loadedWebView, webView.documentID == documentID else {
                    return
                }
                try? webView.load()
            }
        default:
            break
        }
    }
    
}
