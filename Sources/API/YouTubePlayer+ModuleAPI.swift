import Foundation

// MARK: - Module API

public extension YouTubePlayer {
    
    /// Returns the loaded modules of the player.
    func getModules() async throws(APIError) -> [Module] {
        try await self.evaluate(
            javaScript: .youTubePlayer(
                functionName: "getOptions"
            ),
            converter: .typeCast(
                to: [String].self
            )
        )
        .map(Module.init(name:))
    }
    
    /// Returns the options of a module.
    /// - Parameter module: The module to retrieve options for.
    func getModuleOptions(
        for module: Module
    ) async throws(APIError) -> [Module.Option] {
        try await self.evaluate(
            javaScript: try self.moduleJavaScript(
                functionName: "getOptions",
                parameters: [
                    module.name
                ]
            ),
            converter: .typeCast(
                to: [String].self
            )
        )
        .map(Module.Option.init(name:))
    }
    
    /// Sets an option of a module.
    /// - Parameters:
    ///   - module: The module.
    ///   - option: The option.
    ///   - value: The JSON-encodable value. Strings are passed as strings, never evaluated as JavaScript.
    /// - Throws: An API error if encoding or evaluation fails.
    func setModuleOption(
        module: Module,
        option: Module.Option,
        value: some Encodable
    ) async throws(APIError) {
        try await self.evaluate(
            javaScript: try self.moduleJavaScript(
                functionName: "setOption",
                parameters: [
                    module.name,
                    option.name,
                    value
                ]
            )
        )
    }
    
    /// Returns the value of an option for a module.
    /// - Parameters:
    ///   - module: The module
    ///   - option: The option.
    ///   - converter: The response converter.
    func getModuleOption<Value>(
        module: Module,
        option: Module.Option,
        converter: JavaScriptEvaluationResponseConverter<Value>
    ) async throws(APIError) -> Value {
        try await self.evaluate(
            javaScript: try self.moduleJavaScript(
                functionName: "getOption",
                parameters: [
                    module.name,
                    option.name
                ]
            ),
            converter: converter
        )
    }
    
}

// MARK: - Module Arguments

private extension YouTubePlayer {

    /// Builds a module call while preserving JSON argument types and escaping names.
    /// - Parameters:
    ///   - functionName: The module API function.
    ///   - parameters: The arguments to encode individually.
    func moduleJavaScript(
        functionName: String,
        parameters: [any Encodable]
    ) throws(APIError) -> JavaScript {
        do {
            let encoder = JSONEncoder()
            return .youTubePlayer(
                functionName: functionName,
                parameters: try parameters.map { parameter in
                    try JavaScript.encodeParameter(parameter, using: encoder)
                }
            )
        } catch {
            throw .init(
                underlyingError: error,
                reason: "Failed to encode module arguments"
            )
        }
    }

}
