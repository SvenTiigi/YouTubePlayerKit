import Combine
import Foundation
import Testing
@testable import YouTubePlayerKit

// MARK: - YouTubePlayerWebKitTests.LifecycleTests

extension YouTubePlayerWebKitTests {

    @MainActor
    struct LifecycleTests {}

}

// MARK: - Tests

extension YouTubePlayerWebKitTests.LifecycleTests {

    @Test("An offline player releases after layout and teardown without a ready callback")
    func releasesOfflinePlayer() async throws {
        weak var releasedPlayer: YouTubePlayer?
        weak var releasedWebView: YouTubePlayerWebView?
        var subscriptions = Set<AnyCancellable>()
        defer { subscriptions.removeAll() }
        do {
            let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
            try await fixture.waitForPage()
            let player = fixture.player
            releasedPlayer = player
            releasedWebView = player.webView
            player.durationPublisher.sink { _ in }.store(in: &subscriptions)
            player.playbackMetadataPublisher.sink { _ in }.store(in: &subscriptions)
            player.playbackRatePublisher.sink { _ in }.store(in: &subscriptions)
            for width in [320, 480, 640] {
                player.webView.frame = .init(x: 0, y: 0, width: CGFloat(width), height: 240)
            }
            var host: YouTubePlayerHostingView? = .init(player: player)
            #expect(host?.player === player)
            host = nil
            try await fixture.evaluate("void 0")
            #expect(player.state == .idle)
        }
        try await self.waitUntil { releasedPlayer == nil && releasedWebView == nil }
    }

    @Test("A silent document fails for state observers and can recover on late readiness")
    func reportsMissingReadyCallback() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        fixture.player.webView.scheduleReadinessCheck(after: 0)
        try await self.waitUntil { fixture.player.state.isError }
        #expect(fixture.player.state == .error(.iFrameApiFailedToLoad))
        await #expect(throws: YouTubePlayer.APIError.self) {
            try await fixture.player.play()
        }
        try await fixture.emit(name: .ready)
        try await self.waitUntil { fixture.player.state.isReady }
        try await fixture.player.play()
        #expect(try await fixture.calls().filter { $0.name == "playVideo" }.count == 1)
    }

    @Test("A superseded document cannot execute queued commands or time out its replacement")
    func ignoresSupersededDocument() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        var started = false
        let command = Task {
            started = true
            try await fixture.player.play()
        }
        defer { command.cancel() }
        try await self.waitUntil { started }
        fixture.player.webView.scheduleReadinessCheck(after: 0)
        try fixture.player.webView.load()
        try await fixture.waitForPage()
        #expect(fixture.player.state == .idle)
        try await fixture.emit(name: .ready)
        await #expect {
            try await command.value
        } throws: { error in
            (error as? YouTubePlayer.APIError)?.underlyingError is CancellationError
        }
        #expect(try await fixture.calls().filter { $0.name == "playVideo" }.isEmpty)
    }

    @Test("A late response from a previous document cannot overwrite the Swift source")
    func ignoresSupersededQueueResponse() async throws {
        let fixture = YouTubePlayerTestFixture(source: .video(id: "first"))
        try await fixture.waitUntilReady()
        try await fixture.evaluate(
            """
            Object.defineProperty(testPlayerResults, 'loadVideoById', {
                get() {
                    sendYouTubePlayerEvent('onReplaceDocument');
                    return null;
                }
            });
            """
        )
        let subscription = fixture.player.webView.eventSubject.sink { event in
            if event.playerEvent?.name == "onReplaceDocument" {
                fixture.player.parameters.showControls = false
            }
        }
        defer { subscription.cancel() }
        await #expect(throws: YouTubePlayer.APIError.self) {
            try await fixture.player.load(source: .video(id: "obsolete"))
        }
        try await fixture.waitUntilReady()
        #expect(fixture.player.source == .video(id: "first"))
        #expect(try await fixture.value(for: "testPlayerOptions.videoId", as: String.self) == "first")
    }

    @Test("A parameter change from an observer cannot mark the replacement document ready")
    func preservesIdleStateDuringReentrantReload() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        let previousDocumentID = fixture.player.webView.documentID
        var changedParameters = false
        let observation = fixture.player.objectWillChange.sink {
            guard !changedParameters else {
                return
            }
            changedParameters = true
            fixture.player.parameters.showControls = false
        }
        defer { observation.cancel() }
        try await fixture.emit(name: .ready)
        try await self.waitUntil { changedParameters }
        try await fixture.waitForPage()
        #expect(fixture.player.webView.documentID != previousDocumentID)
        #expect(fixture.player.state == .idle)
        try await fixture.emit(name: .ready)
        try await fixture.waitUntilReady()
    }

    @Test("Parameter changes reset readiness and playback before accepting new commands")
    func resetsStateWhenParametersChange() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        try await fixture.emit(name: .ready)
        try await fixture.waitUntilReady()
        try await fixture.emit(name: .stateChange, data: 1)
        try await self.waitUntil { fixture.player.isPlaying }
        let oldDocumentID = fixture.player.webView.documentID
        fixture.player.parameters.showControls = false
        #expect(fixture.player.state == .idle)
        #expect(fixture.player.playbackState == nil)
        var completed = false
        let task = Task {
            try await fixture.player.play()
            completed = true
        }
        defer { task.cancel() }
        try await fixture.waitForPage()
        try await fixture.evaluate(
            """
            window.webkit.messageHandlers.youtubePlayerScriptMessageHandler.postMessage({
                documentID: '\(oldDocumentID.uuidString)', name: 'onReady', data: null
            });
            """
        )
        // A following current-document event gives WebKit time to deliver the stale callback.
        try await fixture.emit(name: .stateChange, data: 5)
        try await self.waitUntil { fixture.player.isCued }
        #expect(fixture.player.state == .idle)
        #expect(!completed)
        #expect(try await fixture.calls().filter { $0.name == "playVideo" }.isEmpty)
        try await fixture.emit(name: .ready)
        try await self.waitUntil { completed }
        try await task.value
        #expect(try await fixture.calls().filter { $0.name == "playVideo" }.count == 1)
    }

    @Test("Object observation announces lifecycle and playback changes before mutation")
    func observesPlayerState() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        var previousStates: [YouTubePlayer.State] = []
        var previousPlaybackStates: [YouTubePlayer.PlaybackState?] = []
        let subscription = fixture.player.objectWillChange.sink {
            previousStates.append(fixture.player.state)
            previousPlaybackStates.append(fixture.player.playbackState)
        }
        defer { subscription.cancel() }
        try await fixture.emit(name: .ready)
        try await fixture.waitUntilReady()
        try await fixture.emit(name: .stateChange, data: 1)
        try await self.waitUntil { fixture.player.isPlaying }
        #expect(previousStates == [.idle, .ready])
        #expect(previousPlaybackStates == [nil, nil])
        try await fixture.emit(name: .stateChange, data: 1)
        try await fixture.emit(name: .stateChange, data: 2)
        try await self.waitUntil { fixture.player.isPaused }
        #expect(previousPlaybackStates == [nil, nil, .playing])
    }

    @Test("Player option strings remain data when embedded in an HTML script")
    func preservesUntrustedOptions() async throws {
        let payload = "</script><script>window.injected = true;</script>\"'🌍\u{2028}\u{2029}"
        let fixture = YouTubePlayerTestFixture(source: .video(id: payload))
        try await fixture.waitUntilReady()
        #expect(try await fixture.value(for: "window.testPlayerOptions.videoId", as: String.self) == payload)
        #expect(try await fixture.value(for: "window.injected === true", as: Bool.self) == false)
    }

    @Test("Commands wait for readiness and execute exactly once")
    func waitsBeforeExecutingCommands() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        try await fixture.clearCalls()
        var started = false
        var result: Result<Void, any Error>?
        let task = Task {
            started = true
            do {
                try await fixture.player.play()
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        defer { task.cancel() }
        try await self.waitUntil { started }
        #expect(try await fixture.calls().isEmpty)
        #expect(result == nil)
        try await fixture.emit(name: .ready)
        try await self.waitUntil { result != nil }
        try #require(result).get()
        #expect(try await fixture.calls().map(\.name) == ["playVideo"])
    }

    @Test("Commands and reload time out without executing later or preventing recovery", .timeLimit(.minutes(1)))
    func timesOutPendingOperations() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        let command = Task { try await fixture.player.play() }
        let reload = Task { try await fixture.player.reload() }
        defer {
            command.cancel()
            reload.cancel()
        }
        for task in [command, reload] {
            await #expect {
                try await task.value
            } throws: { error in
                guard let error = error as? YouTubePlayer.APIError else {
                    return false
                }
                #expect((error.underlyingError as? URLError)?.code == .timedOut)
                #expect(error.reason == "Timed out waiting for the YouTube player to become ready.")
                #expect(error.javaScript == nil)
                return true
            }
        }
        #expect(fixture.player.state == .idle)
        #expect(try await fixture.calls().allSatisfy { $0.name == "setSize" })
        try await fixture.emit(name: .ready)
        try await fixture.waitUntilReady()
        #expect(try await fixture.calls().allSatisfy { $0.name == "setSize" })
        try await fixture.player.play()
        #expect(try await fixture.calls().filter { $0.name != "setSize" }.map(\.name) == ["playVideo"])
    }

    @Test("One readiness timeout does not cancel another wait")
    func isolatesReadinessTimeouts() async throws {
        let player = YouTubePlayer()
        let shortWait = Task { try await player.waitUntilReady(timeout: .milliseconds(30)) }
        let longWait = Task { try await player.waitUntilReady(timeout: .seconds(5)) }
        defer {
            shortWait.cancel()
            longWait.cancel()
        }
        await #expect(throws: YouTubePlayer.APIError.self) {
            try await shortWait.value
        }
        #expect(player.state == .idle)
        player.update(state: .ready)
        try await longWait.value
    }

    @Test("Repeated idle events do not extend the readiness deadline")
    func boundsReadinessDespiteIdleEvents() async throws {
        let player = YouTubePlayer()
        var finished = false
        let waiting = Task {
            defer { finished = true }
            try await player.waitUntilReady(timeout: .milliseconds(100))
        }
        let events = Task {
            while !Task.isCancelled {
                player.stateSubject.send(.idle)
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }
        defer {
            waiting.cancel()
            events.cancel()
        }
        try await self.waitUntil { finished }
        await #expect(throws: YouTubePlayer.APIError.self) {
            try await waiting.value
        }
        #expect(player.state == .idle)
    }

    @Test("Timed-out readiness waits release the player and WebView")
    func releasesTimedOutPlayer() async throws {
        weak var releasedPlayer: YouTubePlayer?
        weak var releasedWebView: YouTubePlayerWebView?
        do {
            let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
            try await fixture.waitForPage()
            releasedPlayer = fixture.player
            releasedWebView = fixture.player.webView
            await #expect(throws: YouTubePlayer.APIError.self) {
                try await fixture.player.waitUntilReady(timeout: .milliseconds(30))
            }
        }
        try await self.waitUntil { releasedPlayer == nil && releasedWebView == nil }
    }

    @Test("Cancelling a readiness wait prevents later JavaScript execution")
    func cancelsPendingCommand() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        try await fixture.clearCalls()
        var started = false
        var result: Result<Void, any Error>?
        let task = Task {
            started = true
            do {
                try await fixture.player.play()
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        defer { task.cancel() }
        try await self.waitUntil { started }
        task.cancel()
        try await self.waitUntil { result != nil }
        guard case .failure(let error) = result else {
            Issue.record("A cancelled command must fail")
            return
        }
        #expect((error as? YouTubePlayer.APIError)?.underlyingError is CancellationError)
        try await fixture.emit(name: .ready)
        try await fixture.waitUntilReady()
        #expect(try await fixture.calls().isEmpty)
    }

    @Test("Already-cancelled commands do not execute even on a ready player")
    func rejectsAlreadyCancelledCommand() async throws {
        let fixture = YouTubePlayerTestFixture()
        try await fixture.waitUntilReady()
        try await fixture.clearCalls()
        let task = Task {
            try await fixture.player.play()
        }
        task.cancel()
        do {
            try await task.value
            Issue.record("A cancelled command must fail")
        } catch {
            #expect((error as? YouTubePlayer.APIError)?.underlyingError is CancellationError)
        }
        #expect(try await fixture.calls().isEmpty)
    }

    @Test("A readiness failure fails waiting commands and later recovery remains usable")
    func propagatesReadinessFailure() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        try await fixture.clearCalls()
        var started = false
        var result: Result<Void, any Error>?
        let task = Task {
            started = true
            do {
                try await fixture.player.play()
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        defer { task.cancel() }
        try await self.waitUntil { started }
        try await fixture.emit(name: .error, data: 100)
        try await self.waitUntil { result != nil }
        guard case .failure(let error) = result,
              let underlyingError = (error as? YouTubePlayer.APIError)?.underlyingError as? YouTubePlayer.Error else {
            Issue.record("The waiting command must retain the player error")
            return
        }
        #expect(YouTubePlayer.State.error(underlyingError) == .error(.notFound))
        #expect(try await fixture.calls().isEmpty)
        try await fixture.player.load(source: .video(id: "recovered-video"))
        #expect(fixture.player.source == .video(id: "recovered-video"))
    }

    @Test("Public reload replaces the document and observes fresh readiness")
    func reloadsReadyPlayer() async throws {
        let fixture = YouTubePlayerTestFixture()
        try await fixture.waitUntilReady()
        try await fixture.evaluate("window.previousDocument = true;")
        var states: [YouTubePlayer.State] = []
        let subscription = fixture.player.stateSubject.sink { states.append($0) }
        defer { subscription.cancel() }
        try await fixture.player.reload()
        #expect(states == [.ready, .idle, .ready])
        #expect(try await fixture.value(for: "window.previousDocument === true", as: Bool.self) == false)
        try await fixture.player.play()
        #expect(try await fixture.calls().contains { $0.name == "playVideo" })
    }

    @Test("Reloading an idle document does not wait for the old player to become ready")
    func reloadsIdlePlayer() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        try await fixture.evaluate("window.previousDocument = true;")
        var result: Result<Void, any Error>?
        let task = Task {
            do {
                try await fixture.player.reload()
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        defer { task.cancel() }
        try await self.waitForReplacementDocument(fixture)
        #expect(result == nil)
        try await fixture.emit(name: .ready)
        try await self.waitUntil { result != nil }
        try #require(result).get()
    }

    @Test("Public reload propagates a player error from the replacement document")
    func propagatesReloadFailure() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        try await fixture.emit(name: .ready)
        try await fixture.waitUntilReady()
        try await fixture.evaluate("window.previousDocument = true;")
        var result: Result<Void, any Error>?
        let task = Task {
            do {
                try await fixture.player.reload()
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        defer { task.cancel() }
        try await self.waitForReplacementDocument(fixture)
        try await fixture.emit(name: .iFrameApiFailedToLoad)
        try await self.waitUntil { result != nil }
        guard case .failure(let error) = result,
              let playerError = error as? YouTubePlayer.Error else {
            Issue.record("Reload must propagate the replacement document's error")
            return
        }
        #expect(YouTubePlayer.State.error(playerError) == .error(.iFrameApiFailedToLoad))
    }

    @Test("Cancelling reload throws instead of reporting success")
    func cancelsReload() async throws {
        let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
        try await fixture.waitForPage()
        try await fixture.evaluate("window.previousDocument = true;")
        var result: Result<Void, any Error>?
        let task = Task {
            do {
                try await fixture.player.reload()
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        defer { task.cancel() }
        try await self.waitForReplacementDocument(fixture)
        task.cancel()
        try await self.waitUntil { result != nil }
        guard case .failure(let error) = result else {
            Issue.record("Cancelled reload must fail")
            return
        }
        #expect(error is CancellationError)
    }

    @Test("Cancelled readiness waits release the player and WebView")
    func releasesCancelledPlayer() async throws {
        weak var releasedPlayer: YouTubePlayer?
        weak var releasedWebView: YouTubePlayerWebView?
        do {
            let fixture = YouTubePlayerTestFixture(automaticallyReady: false)
            try await fixture.waitForPage()
            releasedPlayer = fixture.player
            releasedWebView = fixture.player.webView
            var started = false
            var finished = false
            let task = Task { [player = fixture.player] in
                started = true
                try? await player.play()
                finished = true
            }
            try await self.waitUntil { started }
            task.cancel()
            try await self.waitUntil { finished }
        }
        try await self.waitUntil { releasedPlayer == nil && releasedWebView == nil }
    }

    @Test("Cancellation after dispatch does not leave Swift source behind a successful JavaScript load")
    func preservesDispatchedSourceUpdate() async throws {
        let fixture = YouTubePlayerTestFixture(source: .video(id: "original"))
        try await fixture.waitUntilReady()
        try await fixture.evaluate(
            """
            Object.defineProperty(window.testPlayerResults, 'loadVideoById', {
                get() {
                    sendYouTubePlayerEvent('onCancelOperation');
                    return null;
                }
            });
            """
        )
        var task: Task<Void, any Error>?
        var didComplete = false
        var cancelledBeforeCompletion = false
        let subscription = fixture.player.webView.eventSubject.sink { event in
            if event.playerEvent?.name == "onCancelOperation" {
                cancelledBeforeCompletion = !didComplete
                task?.cancel()
            }
        }
        defer { subscription.cancel() }
        task = Task {
            defer { didComplete = true }
            try await fixture.player.load(source: .video(id: "replacement"))
        }
        try await task?.value
        #expect(cancelledBeforeCompletion)
        #expect(task?.isCancelled == true)
        #expect(fixture.player.source == .video(id: "replacement"))
    }

    @Test("Cancellation during destruction still replaces the destroyed player document")
    func replacesDocumentAfterCancelledDestruction() async throws {
        let fixture = YouTubePlayerTestFixture()
        try await fixture.waitUntilReady()
        try await fixture.evaluate(
            """
            window.previousDocument = true;
            Object.defineProperty(window.testPlayerResults, 'destroy', {
                get() {
                    sendYouTubePlayerEvent('onCancelOperation');
                    return null;
                }
            });
            """
        )
        var task: Task<Void, any Error>?
        var didComplete = false
        var cancelledBeforeCompletion = false
        let subscription = fixture.player.webView.eventSubject.sink { event in
            if event.playerEvent?.name == "onCancelOperation" {
                cancelledBeforeCompletion = !didComplete
                task?.cancel()
            }
        }
        defer { subscription.cancel() }
        task = Task {
            defer { didComplete = true }
            try await fixture.player.reload()
        }
        do {
            try await task?.value
            Issue.record("Reload must report cancellation to its caller")
        } catch {
            #expect(error is CancellationError)
        }
        #expect(cancelledBeforeCompletion)
        try await self.waitForReplacementDocument(fixture)
        try await fixture.waitUntilReady()
        try await fixture.player.play()
    }

}

// MARK: - Waiting

private extension YouTubePlayerWebKitTests.LifecycleTests {

    /// Waits for a main-actor condition without leaving failed operations suspended indefinitely.
    /// - Parameter condition: The condition to observe.
    func waitUntil(
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try #require(condition(), "The lifecycle operation did not complete within five seconds")
    }

    /// Waits until reload has replaced a marked document and installed its local API.
    /// - Parameter fixture: The player fixture.
    func waitForReplacementDocument(
        _ fixture: YouTubePlayerTestFixture
    ) async throws {
        let deadline = Date().addingTimeInterval(WebKitTestSupport.pageLoadTimeout)
        while Date() < deadline {
            let replaced = try? await fixture.value(
                for: "document.readyState === 'complete' && window.previousDocument !== true && typeof youtubePlayer === 'object'",
                as: Bool.self
            )
            if replaced == true {
                return
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try #require(Bool(false), "Reload did not replace the old document within \(WebKitTestSupport.pageLoadTimeout) seconds")
    }

}
