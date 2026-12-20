// MARK: - YouTubePlayer.HTMLBuilder + Playback Resume

extension YouTubePlayer.HTMLBuilder {

    /// Keeps the bookmark in the current document so the built-in play button can resume
    /// a single video after WebKit has suspended the frame and YouTube cues it again.
    static let playbackResumeScript = """
    function createPlaybackResume(options) {
        let videoId = options.videoId;
        let endSeconds = options.playerVars?.end;
        let position = 0;
        let active = false;
        let player;

        function reset() {
            active = false;
            position = 0;
        }

        function capture() {
            if (!active || !videoId) return;
            const seconds = player?.getCurrentTime?.();
            if (Number.isFinite(seconds) && seconds > 0) position = seconds;
        }

        document.addEventListener('visibilitychange', () => {
            if (document.hidden) capture();
        });

        return {
            reset,
            capture,
            didSeek(seconds) {
                // A seek overrides the cue's end and invalidates the previous position.
                endSeconds = undefined;
                if (active) position = seconds;
            },
            select(source) {
                reset();
                videoId = source.videoId;
                endSeconds = source.endSeconds;
            },
            receive(name, event) {
                if (!videoId) return;
                if (name === 'onError') return reset();
                if (name === 'onVideoProgress' && active && Number.isFinite(event?.data) && event.data > 0) {
                    position = event.data;
                }
                if (name !== 'onStateChange' || !event) return;
                player = event.target;
                switch (event.data) {
                case 0: // Ended
                    reset();
                    break;
                case 1: // Playing
                    active = true;
                    break;
                case 2: // Paused
                    capture();
                    break;
                case 5: // Cued
                    const startSeconds = position;
                    // Consume before cueVideoById, which itself emits another cued event.
                    reset();
                    if (startSeconds <= 0 || startSeconds >= endSeconds) return;
                    const url = player?.getVideoUrl?.();
                    if (!url) return;
                    try {
                        if (new URL(url, document.baseURI).searchParams.get('v') !== videoId) return;
                    } catch {
                        return;
                    }
                    const cue = {videoId, startSeconds};
                    if (endSeconds != null) cue.endSeconds = endSeconds;
                    player.cueVideoById(cue);
                    break;
                }
            }
        };
    }
    """

}
