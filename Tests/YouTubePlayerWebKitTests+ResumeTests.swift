import Foundation
import Testing
@testable import YouTubePlayerKit

// MARK: - YouTubePlayerWebKitTests.ResumeTests

extension YouTubePlayerWebKitTests {

    @MainActor
    struct ResumeTests {}

}

// MARK: - Playback Resume

extension YouTubePlayerWebKitTests.ResumeTests {

    @Test("An interrupted video is cued once at its last position without autoplay")
    func resumesAfterNavigation() async throws {
        let fixture = YouTubePlayerTestFixture()
        try await fixture.waitUntilReady()
        try await fixture.player.load(
            source: .video(id: "first"),
            endTime: .init(value: 90, unit: .seconds)
        )
        try await fixture.setResult(42.75, for: "getCurrentTime")
        try await fixture.evaluate(
            """
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 1});
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 2});
            """
        )
        try await fixture.setResult(0, for: "getCurrentTime")
        try await fixture.clearCalls()
        try await fixture.evaluate(
            """
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: -1});
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 5});
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 5});
            """
        )
        #expect(try await fixture.calls() == [
            .init(name: "getVideoUrl", arguments: []),
            .init(name: "cueVideoById", arguments: [.object([
                "videoId": .string("first"),
                "startSeconds": .number(42.75),
                "endSeconds": .number(90)
            ])])
        ])
        #expect(fixture.player.isCued)
    }

    @Test("Progress survives a direct transition from playing to cued")
    func resumesWithoutPauseEvent() async throws {
        let fixture = YouTubePlayerTestFixture(source: .video(id: "first"))
        try await fixture.waitUntilReady()
        try await fixture.clearCalls()
        try await fixture.evaluate(
            """
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 1});
            testPlayerOptions.events.onVideoProgress({target: youtubePlayer, data: 24});
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 5});
            """
        )
        #expect(try await fixture.calls().last == .init(name: "cueVideoById", arguments: [
            .object(["videoId": .string("first"), "startSeconds": .number(24)])
        ]))
    }

    @Test("Seeking a paused video preserves the new position when the video is cued again")
    func resumesAfterPausedSeek() async throws {
        let fixture = YouTubePlayerTestFixture(source: .video(id: "first"))
        try await fixture.waitUntilReady()
        try await fixture.player.cue(
            source: .video(id: "first"),
            endTime: .init(value: 40, unit: .seconds)
        )
        try await fixture.evaluate(
            """
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 1});
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 2});
            """
        )
        try await fixture.player.seek(to: .init(value: 45, unit: .seconds))
        try await fixture.setResult(0, for: "getCurrentTime")
        try await fixture.clearCalls()
        try await fixture.evaluate("testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 5});")
        #expect(try await fixture.calls().last == .init(name: "cueVideoById", arguments: [
            .object(["videoId": .string("first"), "startSeconds": .number(45)])
        ]))
    }

    @Test(
        "An intentional change discards the previous resume position",
        arguments: ["stop", "cue", "load", "seek", "ended", "error", "differentVideo", "playlist"]
    )
    func discardsObsoletePosition(
        change: String
    ) async throws {
        let fixture = YouTubePlayerTestFixture(source: .video(id: "first"))
        try await fixture.waitUntilReady()
        try await fixture.evaluate(
            """
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 1});
            testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 2});
            """
        )
        switch change {
        case "stop":
            try await fixture.player.stop()
        case "cue":
            try await fixture.player.cue(source: .video(id: "first"))
        case "load":
            try await fixture.player.load(source: .video(id: "first"))
        case "seek":
            try await fixture.player.seek(to: .init(value: 0, unit: .seconds))
        case "ended":
            try await fixture.evaluate("testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 0});")
        case "error":
            try await fixture.evaluate("testPlayerOptions.events.onError({target: youtubePlayer, data: 100});")
        case "differentVideo":
            try await fixture.setResult("https://www.youtube.com/watch?v=other", for: "getVideoUrl")
        default:
            try await fixture.player.cue(source: .playlist(id: "PLfixture"))
        }
        try await fixture.clearCalls()
        try await fixture.evaluate("testPlayerOptions.events.onStateChange({target: youtubePlayer, data: 5});")
        #expect(try await fixture.calls().allSatisfy { $0.name == "getVideoUrl" })
    }

}
