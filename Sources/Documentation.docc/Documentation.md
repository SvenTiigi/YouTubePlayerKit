# ``YouTubePlayerKit``

A Swift Package to easily play YouTube videos.

## Overview

YouTubePlayerKit is [available on GitHub](https://github.com/SvenTiigi/YouTubePlayerKit).

```swift
import SwiftUI
import YouTubePlayerKit

struct ContentView: View {

    var body: some View {
        //  WWDC 2019 Keynote
        YouTubePlayerView(
            "https://youtube.com/watch?v=psL_5RIBqnY"
        )
    }

}
```

- Play YouTube videos with just one line of code 📺
- Native integration with the YouTube iFrame Player API
- Typed access to supported YouTube iFrame [APIs](https://developers.google.com/youtube/iframe_api_reference) 👩‍💻👨‍💻
- Support for SwiftUI, UIKit and AppKit 🧑‍🎨
- Runs on iOS, macOS and visionOS 📱 🖥 👓

> Important: 
> The following limitations apply:
> - Audio background playback is not supported,
> - Simultaneous playback of multiple YouTube players is not supported,
> - Controlling playback of 360° videos is not supported.

> Tip:
> See ``YouTubePlayer`` for a full overview of all available APIs. 

Integrating apps must keep the player visible, unobscured, and at least 200 × 200 points in size. Custom `overlay` content in ``YouTubePlayerView`` appears below the player. Enable autoplay only when more than half of the player is visible. See [YouTube's requirements](https://developers.google.com/youtube/terms/required-minimum-functionality).

Undocumented YouTube extensions are marked experimental and can stop working independently of a package update.

## Playback and recovery

Keep a single ``YouTubePlayer`` instance across navigation. The default HTML provider can restore a single video's last known position when the same document unexpectedly returns to the cued state. It does not start playback automatically or persist positions across reloads.

Use ``YouTubePlayer/cue(source:startTime:endTime:index:)`` to prepare a start time without playback. Observe ``YouTubePlayer/playbackStatePublisher`` for the resulting state. Use ``YouTubePlayer/reload()`` to retry a failed document when connectivity returns.

## Topics

### Creating a YouTubePlayer

- ``YouTubePlayer/init(source:parameters:configuration:isLoggingEnabled:)``
- ``YouTubePlayer/init(url:)``
- ``YouTubePlayer/init(urlString:)``

### Displaying a YouTubePlayer

- ``YouTubePlayerView``
- ``YouTubePlayerViewController``
- ``YouTubePlayerHostingView``

### Interacting with a YouTubePlayer

- ``YouTubePlayer/play()``
- ``YouTubePlayer/pause()``
- ``YouTubePlayer/stop()``
- ``YouTubePlayer/load(source:startTime:endTime:index:)``
- ``YouTubePlayer/cue(source:startTime:endTime:index:)``
