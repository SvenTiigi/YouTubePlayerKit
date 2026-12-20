# Upgrading YouTubePlayerKit from 2.x to 3.0

Swift 6.0, iOS 15, macOS 12 and visionOS 1 remain supported. The usual player initializers, SwiftUI view, UIKit and AppKit hosts, playback commands and Combine publishers keep their call sites. In SwiftPM, update the minimum package version to `3.0.0` once the tag is available.

## SwiftUI and player lifetime

Keep one player for the lifetime of a playback session. A parent can own it with `@StateObject` and pass it into a detail screen. Supplying a different instance now replaces the displayed WebView. For a different video in the same session, call `load(source:)` or `cue(source:)` on the existing player.

The SwiftUI player reserves at least 200 × 200 points. The existing `overlay` closure now renders **below** the player so it leaves the controls and branding visible. Allow extra vertical space if you use a fixed frame. See [YouTube's player requirements](https://developers.google.com/youtube/terms/required-minimum-functionality).

Player equality and hashing now use object identity. A player remains a stable key in sets and dictionaries after its source or parameters change. To compare configurations, compare the relevant properties directly.

## Event names and custom HTML

`YouTubePlayer.Event.Name` is an extensible string-backed type. Known constants such as `.ready` and `.stateChange` still work. Add a `default` branch to exhaustive switches. Remove optional binding and force unwraps from `Name(rawValue:)`, which now accepts unknown names. Use `Name.allCases.contains(name)` to check for a known event.

The bridge preserves empty strings and the literal string `"null"`. If you create event payloads yourself, replace `Event.Data(urlQueryItem:)` with `queryItem.value.map { YouTubePlayer.Event.Data(value: $0) }`. Filter whitespace and sentinel strings explicitly if needed.

The default provider handles the WebKit bridge automatically. To subscribe to another event, add its name to `HTMLBuilder.additionalEventNames`.

Custom providers must replace callback URL navigation with a main-frame script message. The removed settings are `youTubePlayerEventCallbackURLScheme` and `youTubePlayerEventCallbackDataParameterName`. Saved 2.x builder settings decode with the new bridge defaults. Prefer wrapping `HTMLBuilder.defaultHTMLProvider()` so the generated page keeps document filtering, resizing and playback recovery.

If you supply the complete HTML yourself, assign the player to the configured property on `window`. Post events through `youTubePlayerScriptMessageHandlerName`. With the default handler name, an event listener can forward a state change like this.

```javascript
function onStateChange(event) {
    window.webkit.messageHandlers.youtubePlayerScriptMessageHandler.postMessage({
        name: "onStateChange",
        data: event.data
    });
}
```

Forward `onReady` before sending commands. Forward `onError` with its numeric code and `onIframeApiFailedToLoad` if initialization fails. Use JSON-compatible payloads. Missing or null data maps to Swift `nil`.

## Module options

`setModuleOption(module:option:value:)` now takes an `Encodable` value. Pass native strings, numbers, booleans, arrays and dictionaries directly. If you previously passed a JSON or JavaScript expression as a string, pass the structured value instead. Custom types that only conformed to `LosslessStringConvertible` need an `Encodable` implementation or conversion to the expected native type.

## Playback behavior

- When the same single video unexpectedly becomes cued, the default provider uses the last available position within that document. This requires a position sample and a matching video URL. Playlists, new documents and new player instances do not inherit that position.
- Commands wait up to 30 seconds for readiness and up to 30 seconds for a WebKit reply. A document still idle after 45 seconds reports `.iFrameApiFailedToLoad`. A later ready event can recover. Call `reload()` to explicitly retry. Avoid automatically retrying a timed-out command that may already have executed.
- `currentTimePublisher` reads the [IFrame API](https://developers.google.com/youtube/iframe_api_reference#getCurrentTime) while subscribed and ready. Store the publisher to share its polling across subscribers. It suppresses consecutive duplicate times.
- `restrictRelatedVideosToSameChannel: true` now sends `rel=0`. Remove any inversion previously used to work around the old mapping.
- Shared video URLs cannot override the app's origin. The default HTTPS origin uses the main bundle identifier. If the environment lacks an identifier, supply the app's HTTPS origin in `Parameters.originURL`. For error 153, check the [client identification requirements](https://developers.google.com/youtube/terms/required-minimum-functionality). The analytics parameter `referrerURL` serves a separate purpose.
