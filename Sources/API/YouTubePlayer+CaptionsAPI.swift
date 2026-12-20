import Foundation

// MARK: - Captions API

public extension YouTubePlayer {
    
    /// Sets the font size of the captions displayed in the player.
    /// - Parameter fontSize: The font size
    func setCaptions(
        fontSize: CaptionsFontSize
    ) async throws(APIError) {
        try await self.setModuleOption(
            module: .captions,
            option: .fontSize,
            value: fontSize.value
        )
    }
    
    /// Reloads the captions data for the video that is currently playing.
    func reloadCaptions() async throws(APIError) {
        try await self.setModuleOption(
            module: .captions,
            option: .reload,
            value: true
        )
    }
    
    /// Sets the language of the captions.
    /// - Warning: Experimental. This uses undocumented YouTube behavior and may change or stop working without notice.
    /// - Parameter languageCode: The language code.
    func setCaptions(
        languageCode: CaptionsLanguageCode
    ) async throws(APIError) {
        try await self.setModuleOption(
            module: .captions,
            option: .track,
            value: ["languageCode": languageCode]
        )
    }
    
    /// Returns the current captions track.
    /// - Warning: Experimental. This uses undocumented YouTube behavior and may change or stop working without notice.
    func getCaptionsTrack() async throws(APIError) -> CaptionsTrack {
        try await self.getModuleOption(
            module: .captions,
            option: .track,
            converter: .typeCast(
                to: [String: Any].self
            )
            .decode()
        )
    }
    
    /// Returns the captions tracks.
    /// - Warning: Experimental. This uses undocumented YouTube behavior and may change or stop working without notice.
    func getCaptionsTracks() async throws(APIError) -> [CaptionsTrack] {
        try await self.getModuleOption(
            module: .captions,
            option: .tracklist,
            converter: .typeCast(
                to: [[String: Any]].self
            )
            .decode()
        )
    }
    
    /// Returns the captions translation languges.
    /// - Warning: Experimental. This uses undocumented YouTube behavior and may change or stop working without notice.
    func getCaptionsTranslationLanguages() async throws(APIError) -> [CaptionsTranslationLanguage] {
        try await self.getModuleOption(
            module: .captions,
            option: .translationLanguages,
            converter: .typeCast(
                to: [[String: Any]].self
            )
            .decode()
        )
    }
    
}
