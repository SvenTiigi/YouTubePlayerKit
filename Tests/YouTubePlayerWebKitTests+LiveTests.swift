import Foundation
import Testing
@testable import YouTubePlayerKit

// MARK: - YouTubePlayerWebKitTests.LiveTests

extension YouTubePlayerWebKitTests {

    @MainActor
    struct LiveTests {}

}

// MARK: - Live IFrame API

extension YouTubePlayerWebKitTests.LiveTests {

    @Test(
        "The public YouTube IFrame API accepts commands without autoplay",
        .enabled(if: ProcessInfo.processInfo.environment["YOUTUBEPLAYERKIT_LIVE_TESTS"] == "1"),
        .timeLimit(.minutes(1))
    )
    func connectsToYouTube() async throws {
        let player = YouTubePlayer(
            source: .video(id: "M7lc1UVf-VE"),
            parameters: .init(autoPlay: false),
            configuration: .init(
                useNonPersistentWebsiteDataStore: true,
                openURLAction: .init { _, _ in }
            )
        )
        WebKitTestSupport.prepareForOffscreenUse(player.webView)
        player.webView.frame = .init(x: 0, y: 0, width: 640, height: 360)
        try await player.waitUntilReady()
        #expect(try await player.getPlaybackState() != .playing)
        #expect(try await player.getVideoURL().contains("M7lc1UVf-VE"))
        try await player.mute()
        try await player.cue(
            source: .video(id: "M7lc1UVf-VE"),
            startTime: .init(value: 12, unit: .seconds)
        )
        #expect(try await player.getCurrentTime().value.isFinite)
        let deadline = Date().addingTimeInterval(10)
        while !player.isCued, !player.state.isError, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(player.isCued)
        #expect(try await player.isMuted())
        #expect(try await player.getCurrentTime().value == 12)
        #expect(try await player.getDuration().value > 0)
    }

}
