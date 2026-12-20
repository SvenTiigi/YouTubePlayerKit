import Combine
import Foundation
import WebKit

// MARK: - State API

public extension YouTubePlayer {
    
    /// The current YouTube player state.
    var state: State {
        self.stateSubject.value
    }
    
    /// A Publisher that emits the current YouTube player state.
    var statePublisher: some Publisher<State, Never> {
        self.stateSubject
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
    }
    
}

// MARK: - Playback API

public extension YouTubePlayer {
    
    /// The current YouTube player playback state, if available.
    var playbackState: PlaybackState? {
        self.playbackStateSubject.value
    }
    
    /// A Boolean value that determines if the player is currently playing.
    var isPlaying: Bool {
        self.playbackState == .playing
    }
    
    /// A Boolean value that determines if the player is currently paused.
    var isPaused: Bool {
        self.playbackState == .paused
    }
    
    /// A Boolean value that determines if the player is currently buffering.
    var isBuffering: Bool {
        self.playbackState == .buffering
    }
    
    /// A Boolean value that determines if the player is currently cued.
    var isCued: Bool {
        self.playbackState == .cued
    }
    
    /// A Boolean value that determines if the player is ended.
    var isEnded: Bool {
        self.playbackState == .ended
    }
    
    /// A Publisher that emits the current YouTube player playback state.
    var playbackStatePublisher: some Publisher<PlaybackState, Never> {
        self.playbackStateSubject
            .removeDuplicates()
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
    }
    
    /// A Publisher that emits the current YouTube player playback quality.
    var playbackQualityPublisher: some Publisher<PlaybackQuality, Never> {
        self.eventPublisher
            .compactMap { event in
                guard event.name == .playbackQualityChange,
                      let playbackQualityName = event.data?.value else {
                    return nil
                }
                return .init(
                    name: playbackQualityName
                )
            }
    }
    
    /// Returns a number between 0 and 1 that specifies the percentage of the video that the player shows as buffered.
    func getVideoLoadedFraction() async throws(APIError) -> Double {
        try await self.evaluate(
            javaScript: .youTubePlayer(
                functionName: "getVideoLoadedFraction"
            ),
            converter: .typeCast()
        )
    }
    
    /// Returns the playback state of the player video.
    func getPlaybackState() async throws(APIError) -> PlaybackState {
        .init(
            value: try await self.evaluate(
                javaScript: .youTubePlayer(
                    functionName: "getPlayerState"
                ),
                converter: .typeCast(
                    to: Int.self
                )
            )
        )
    }
    
    /// Returns the elapsed time in seconds since the video started playing.
    func getCurrentTime() async throws(APIError) -> Measurement<UnitDuration> {
        let documentID = self.webView.documentID
        let source = self.source
        let command = JavaScript.youTubePlayer(functionName: "getCurrentTime")
        // The IFrame API can temporarily return undefined between cue and onStateChange.
        // Retry only that response. Exceptions and incompatible types fail immediately.
        for delay in [50, 100, 200, 400] {
            if let seconds = try await self.evaluate(
                javaScript: command,
                converter: .typeCast(to: Double?.self)
            ) {
                return .init(value: seconds, unit: .seconds)
            }
            do {
                try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
                guard self.webView.documentID == documentID, self.source == source else {
                    throw CancellationError()
                }
            } catch {
                throw .init(underlyingError: error, reason: "The playback time request was cancelled.")
            }
        }
        return .init(
            value: try await self.evaluate(javaScript: command, converter: .typeCast()),
            unit: .seconds
        )
    }
    
    /// A Publisher that emits the current elapsed playback time using the official `getCurrentTime` API.
    ///
    /// Queries immediately when ready and every 250 milliseconds while subscribed and ready,
    /// including while paused so seeking remains observable. Consecutive duplicate values are omitted.
    /// Subscribers to the same publisher instance share polling. Cancelling the last subscription
    /// stops the timer and any pending getter. Failed queries are skipped and retried on the next tick.
    var currentTimePublisher: some Publisher<Measurement<UnitDuration>, Never> {
        self.statePublisher
            .map { state -> AnyPublisher<Void, Never> in
                guard state == .ready else {
                    return Empty().eraseToAnyPublisher()
                }
                return Timer.publish(every: 0.25, on: .main, in: .common)
                    .autoconnect()
                    .map { _ in }
                    .prepend(())
                    .eraseToAnyPublisher()
            }
            .switchToLatest()
            .flatMap(maxPublishers: .max(1)) { [weak self] _ -> AnyPublisher<Measurement<UnitDuration>, Never> in
                guard let self, self.state == .ready else {
                    return Empty().eraseToAnyPublisher()
                }
                let documentID = self.webView.documentID
                return self.valuePublisher { player in
                    guard player.state == .ready, player.webView.documentID == documentID else {
                        throw CancellationError()
                    }
                    let time = try await player.getCurrentTime()
                    guard player.state == .ready, player.webView.documentID == documentID else {
                        throw CancellationError()
                    }
                    return time
                }
                .eraseToAnyPublisher()
            }
            .removeDuplicates()
            .share()
    }

    /// Returns the current playback metadata.
    /// - Warning: Experimental. This uses undocumented YouTube behavior and may change or stop working without notice.
    func getPlaybackMetadata() async throws(APIError) -> PlaybackMetadata {
        try await self.evaluate(
            javaScript: .youTubePlayer(
                functionName: "getVideoData"
            ),
            converter: .typeCast(
                to: [String: Any].self
            )
            .decode(
                decoder: {
                    let jsonDecoder = JSONDecoder()
                    jsonDecoder.keyDecodingStrategy = .convertFromSnakeCase
                    return jsonDecoder
                }()
            )
        )
    }
    
    /// A Publisher that emits the current playback metadata.
    /// - Warning: This Publisher relies on the unoffical `.videoDataChange` event and its behavior and availability may change.
    var playbackMetadataPublisher: some Publisher<PlaybackMetadata, Never> {
        self.statePublisher
            .filter(\.isReady)
            .map { _ in }
            .merge(
                with: self.eventPublisher
                    .filter { $0.name == .videoDataChange }
                    .map { _ in }
            )
            .receive(on: DispatchQueue.main)
            .flatMap { [weak self] _ -> AnyPublisher<PlaybackMetadata, Never> in
                guard let self else {
                    return Empty().eraseToAnyPublisher()
                }
                return self.valuePublisher { player in
                    try await player.getPlaybackMetadata()
                }
                .eraseToAnyPublisher()
            }
            .share()
    }
    
}

// MARK: - Playback Control API

public extension YouTubePlayer {
    
    /// A Publisher that emits whenever autoplay or scripted video playback features were blocked.
    var autoplayBlockedPublisher: some Publisher<Void, Never> {
        self.eventPublisher
            .filter { $0.name == .autoplayBlocked }
            .map { _ in }
    }
    
    /// Plays the currently cued/loaded video.
    func play() async throws(APIError) {
        try await self.evaluate(
            javaScript: .youTubePlayer(
                functionName: "playVideo"
            )
        )
    }
    
    /// Pauses the currently playing video.
    func pause() async throws(APIError) {
        try await self.evaluate(
            javaScript: .youTubePlayer(
                functionName: "pauseVideo"
            )
        )
    }
    
    /// Stops and cancels loading of the current video.
    func stop() async throws(APIError) {
        try await self.evaluate(
            javaScript: """
            \(.youTubePlayer).stopVideo();
            document.youTubePlayerResume?.reset();
            """
        )
    }
    
    /// Seeks to a specified time in the video.
    /// - Important: YouTube starts playback when seeking from a cued state.
    /// To prepare a video without starting playback, use `cue(source:startTime:endTime:index:)`.
    /// - Parameters:
    ///   - time: The parameter identifies the time to which the player should advance.
    ///   - allowSeekAhead: Determines whether the player will make a new request to the server. Default value `true`
    func seek(
        to time: Measurement<UnitDuration>,
        allowSeekAhead: Bool = true
    ) async throws(APIError) {
        let seconds = time.converted(to: .seconds).value
        guard seconds.isFinite else {
            throw .init(reason: "The seek time must be finite.")
        }
        let target = max(0, seconds)
        try await self.evaluate(
            javaScript: """
            \(.youTubePlayer).seekTo(\(target), \(allowSeekAhead));
            document.youTubePlayerResume?.didSeek(\(target));
            """
        )
    }
    
    /// Fast forward by the given time.
    /// - Parameters:
    ///   - time: The time to fast forward.
    ///   - allowSeekAhead: Determines whether the player will make a new request to the server. Default value `true`
    func fastForward(
        by time: Measurement<UnitDuration>,
        allowSeekAhead: Bool = true
    ) async throws(APIError) {
        try await self.seek(
            to: try await self.getCurrentTime() + time,
            allowSeekAhead: allowSeekAhead
        )
    }
    
    /// Rewind by the given time.
    /// - Parameters:
    ///   - time: The time to rewind.
    ///   - allowSeekAhead: Determines whether the player will make a new request to the server. Default value `true`
    func rewind(
        by time: Measurement<UnitDuration>,
        allowSeekAhead: Bool = true
    ) async throws(APIError) {
        try await self.seek(
            to: try await self.getCurrentTime() - time,
            allowSeekAhead: allowSeekAhead
        )
    }
    
    /// Pauses any current picture-in-picture and fullscreen media playback.
    func pauseMediaPlayback() async {
        await self.webView.pauseAllMediaPlayback()
    }
    
    /// Changes whether the underlying `WKWebView` instance is suspending playback of all media in the page.
    /// - Parameter isSuspended: A Boolean whether media playback should be suspended or resumed.
    /// - Important: Pass true to pause all media the web view is playing. Neither the user nor the webpage can resume playback until you call this method again with false.
    func setMediaPlaybackSuspended(
        _ isSuspended: Bool
    ) async {
        await self.webView.setAllMediaPlaybackSuspended(isSuspended)
    }
    
    /// Requests the media playback status of the underlying `WKWebView` instance.
    func requestMediaPlaybackState() async -> WebKit.WKMediaPlaybackState {
        await self.webView.requestMediaPlaybackState()
    }
    
    /// Closes any current picture-in-picture and fullscreen media presentation.
    func closeMediaPresentation() async {
        await self.webView.closeAllMediaPresentations()
    }
    
    /// A Publisher that emits the fullscreen state.
    /// - Warning: This Publisher relies on the unoffical `.fullscreenChange` event and its behavior and availability may change.
    var fullscreenStatePublisher: some Publisher<FullscreenState, Never> {
        self.eventPublisher
            .compactMap { event in
                guard event.name == .fullscreenChange else {
                    return nil
                }
                return try? event.data?.jsonValue(as: FullscreenState.self)
            }
    }
    
    /// Requests web fullscreen mode, applicable only if `configuration.fullscreenMode` is set to `.web`.
    /// - Important: This function only executes if the configuration's ``YouTubePlayer/FullscreenMode`` of the ``YouTubePlayer/Configuration`` is set to `.web`.
    /// - Returns: `true` if the browser accepted the request, or `false` if web fullscreen
    ///   is disabled or unavailable. Older synchronous APIs report successful dispatch.
    /// - Throws: An API error when JavaScript throws or the browser rejects the request.
    func requestWebFullscreen() async throws(APIError) -> Bool {
        guard self.configuration.fullscreenMode == .web else {
            return false
        }
        return try await self.webView.evaluate(
            javaScript: .init(
                """
                (async () => {
                    const iframe = document.querySelector('iframe');
                    const request = iframe?.requestFullscreen || iframe?.webkitRequestFullscreen ||
                        iframe?.requestFullScreen || iframe?.webkitRequestFullScreen;
                    if (typeof request !== 'function') return false;
                    await request.call(iframe);
                    return true;
                })();
                """
            ),
            converter: .typeCast(),
            awaitingPromise: true
        )
    }
    
    /// The web fullscreen state of the underlying `WKWebView` instance.
    /// - Important: This property only indicates the fullscreen state when the ``YouTubePlayer/FullscreenMode`` of the ``YouTubePlayer/Configuration`` is set to `.web`.
    /// **It does not reflect the fullscreen state when playing a video in fullscreen using the `.system` mode.**
    /// - SeeAlso: ``YouTubePlayer/fullscreenStatePublisher``
    @available(iOS 16.0, macOS 13.0, visionOS 1.0, *)
    var webFullscreenState: WebKit.WKWebView.FullscreenState {
        self.webView.fullscreenState
    }
    
    /// A Publisher that emits the web fullscreen state of the underlying `WKWebView` instance.
    /// - Important: The value of this publisher only indicates the fullscreen state when the ``YouTubePlayer/FullscreenMode`` of the ``YouTubePlayer/Configuration`` is set to `.web`.
    /// **It does not reflect the fullscreen state when playing a video in fullscreen using the `.system` mode.**
    /// - SeeAlso: ``YouTubePlayer/fullscreenStatePublisher``
    @available(iOS 16.0, macOS 13.0, visionOS 1.0, *)
    var webFullScreenStatePublisher: some Publisher<WebKit.WKWebView.FullscreenState, Never> {
        self.webView
            .publisher(
                for: \.fullscreenState,
                options: [.new]
            )
    }
    
}

// MARK: - Playback Rate API

public extension YouTubePlayer {
    
    /// A Publisher that emits the current YouTube player playback rate.
    var playbackRatePublisher: some Publisher<PlaybackRate, Never> {
        self.statePublisher
            .filter(\.isReady)
            .flatMap { [weak self] _ -> AnyPublisher<PlaybackRate, Never> in
                guard let self else {
                    return Empty().eraseToAnyPublisher()
                }
                return self.valuePublisher { player in
                    try await player.getPlaybackRate()
                }
                .eraseToAnyPublisher()
            }
            .merge(
                with: self.eventPublisher
                    .compactMap { event in
                        guard event.name == .playbackRateChange else {
                            return nil
                        }
                        return event
                            .data?
                            .value(as: Double.self)
                            .flatMap(PlaybackRate.init(value:))
                    }
            )
            .share()
    }
    
    /// This function retrieves the playback rate of the currently playing video.
    func getPlaybackRate() async throws(APIError) -> PlaybackRate {
        .init(
            value: try await self.evaluate(
                javaScript: .youTubePlayer(
                    functionName: "getPlaybackRate"
                ),
                converter: .typeCast(
                    to: Double.self
                )
            )
        )
    }
    
    /// This function sets the suggested playback rate for the current video.
    /// - Parameters:
    ///   - playbackRate: The playback rate
    func set(
        playbackRate: PlaybackRate
    ) async throws(APIError) {
        guard playbackRate.value.isFinite, playbackRate.value > 0 else {
            throw .init(reason: "The playback rate must be finite and positive.")
        }
        try await self.evaluate(
            javaScript: .youTubePlayer(
                functionName: "setPlaybackRate",
                parameters: [
                    playbackRate.value
                ]
            )
        )
    }
    
    /// This function returns the set of playback rates in which the current video is available.
    func getAvailablePlaybackRates() async throws(APIError) -> [PlaybackRate] {
        try await self.evaluate(
            javaScript: .youTubePlayer(
                functionName: "getAvailablePlaybackRates"
            ),
            converter: .typeCast(
                to: [Double].self
            )
        )
        .map(PlaybackRate.init(value:))
    }
    
}

// MARK: - Video Information

public extension YouTubePlayer {
    
    /// Returns a Boolean indicating if the detailed video statistics and technical information are visible.
    /// - Warning: Experimental. This uses undocumented YouTube behavior and may change or stop working without notice.
    func isStatsForNerdsVisible() async throws(APIError) -> Bool {
        try await self.evaluate(
            javaScript: .youTubePlayer(
                functionName: "isVideoInfoVisible"
            ),
            converter: .typeCast()
        )
    }
    
    /// Toggles the visibility of detailed video statistics and technical information.
    /// - Warning: Experimental. This uses undocumented YouTube behavior and may change or stop working without notice.
    ///
    /// This function controls the display of advanced video metrics, similar to YouTube's
    /// "Stats for Nerds" feature. When enabled, it shows technical details such as:
    /// - Video codec information
    /// - Buffer health
    /// - Connection speed
    /// - Frame drop statistics
    /// - Parameter isVisible: Controls the visibility of the statistics overlay.
    ///   - `true` to display the statistics
    ///   - `false` to hide them
    func setStatsForNerds(isVisible: Bool) async throws(APIError) {
        try await self.evaluate(
            javaScript: .youTubePlayer(
                functionName: isVisible ? "showVideoInfo" : "hideVideoInfo"
            )
        )
    }
    
    /// Retrieve the YouTube player information.
    /// - Warning: Experimental. This uses undocumented YouTube behavior and may change or stop working without notice.
    func getInformation() async throws(APIError) -> Information {
        try await self.evaluate(
            javaScript: .youTubePlayer(operator: "playerInfo"),
            converter: .typeCast(
                to: [String: Any].self
            )
            .decode()
        )
    }
    
    /// Returns the duration in seconds of the currently playing video.
    func getDuration() async throws(APIError) -> Measurement<UnitDuration> {
        .init(
            value: try await self.evaluate(
                javaScript: .youTubePlayer(
                    functionName: "getDuration"
                ),
                converter: .typeCast(
                    to: Double.self
                )
            ),
            unit: .seconds
        )
    }
    
    /// Emits the video duration at readiness and when playback starts or a video is cued.
    /// YouTube may report zero until the video's metadata is available.
    var durationPublisher: some Publisher<Measurement<UnitDuration>, Never> {
        self.statePublisher
            .filter(\.isReady)
            .map { _ in }
            .merge(
                with: self.eventPublisher
                    .filter { event in
                        guard event.name == .stateChange,
                              let value = event.data?.value(as: Int.self) else {
                            return false
                        }
                        let state = PlaybackState(value: value)
                        return state == .playing || state == .cued
                    }
                    .map { _ in }
            )
            .receive(on: DispatchQueue.main)
            .flatMap { [weak self] _ -> AnyPublisher<Measurement<UnitDuration>, Never> in
                guard let self else {
                    return Empty().eraseToAnyPublisher()
                }
                return self.valuePublisher { player in
                    try await player.getDuration()
                }
                .eraseToAnyPublisher()
            }
            .removeDuplicates()
            .share()
    }
    
    /// Returns the YouTube.com URL for the currently loaded/playing video.
    func getVideoURL() async throws(APIError) -> String {
        try await self.evaluate(
            javaScript: .youTubePlayer(
                functionName: "getVideoUrl"
            ),
            converter: .typeCast()
        )
    }
    
    /// Returns the embed code for the currently loaded/playing video
    func getVideoEmbedCode() async throws(APIError) -> String {
        do {
            return try await self.evaluate(
                javaScript: .youTubePlayer(
                    functionName: "getVideoEmbedCode"
                ),
                converter: .typeCast()
            )
        } catch {
            // Perform fallback to retrieve the video embed code via the information
            // The `getVideoEmbedCode` sometimes fails due to an invalid width or height property
            guard let videoEmbedCode = try? await self.getInformation().videoEmbedCode else {
                // Otherwise rethrow error
                throw error
            }
            // Return video embed code
            return videoEmbedCode
        }
    }
    
}

// MARK: - Asynchronous Values

private extension YouTubePlayer {

    /// Starts an asynchronous getter on subscription and cancels it with its subscription.
    /// - Parameter operation: The getter to perform while the player is available.
    /// - Returns: A publisher that completes without a value when the getter fails.
    /// - Note: Subscription and delivery run on the main queue to preserve actor isolation.
    func valuePublisher<Output: Sendable>(
        operation: @escaping @MainActor @Sendable (YouTubePlayer) async throws -> Output
    ) -> some Publisher<Output, Never> {
        Deferred { [weak self] in
            var task: Task<Void, Never>?
            let future = Future<Output?, Never> { promise in
                task = Task { @MainActor [weak self] in
                    guard let self, self.state.isReady, !Task.isCancelled else {
                        promise(.success(nil))
                        return
                    }
                    let value = try? await operation(self)
                    promise(.success(Task.isCancelled ? nil : value))
                }
            }
            let pendingTask = task
            return future
                .compactMap { $0 }
                .handleEvents(receiveCancel: { @Sendable in
                    pendingTask?.cancel()
                })
                .receive(on: DispatchQueue.main)
        }
        .subscribe(on: DispatchQueue.main)
    }

}

// MARK: - View Lifecycle

extension YouTubePlayer {

    /// Pauses during teardown without waiting for an offline document to become ready.
    func pauseIfReady() async {
        guard self.state.isReady else {
            return
        }
        try? await self.pause()
    }

}
