import Carbon.HIToolbox
import Foundation

public enum EndpointProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case openAICompatible = "openai_compatible"
    case ollamaNative = "ollama_native"
    case anthropicMessages = "anthropic_messages"
    case customJSON = "custom_json"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAICompatible: return "OpenAI-Compatible"
        case .ollamaNative: return "Ollama Native"
        case .anthropicMessages: return "Anthropic Messages"
        case .customJSON: return "Custom HTTP / JSON"
        }
    }

    public var subtitle: String {
        switch self {
        case .openAICompatible:
            return "LM Studio, Ollama /v1, llama.cpp, MLX, vLLM, OpenRouter, OpenAI"
        case .ollamaNative:
            return "Ollama /api/chat or /api/generate"
        case .anthropicMessages:
            return "Anthropic /v1/messages API"
        case .customJSON:
            return "Any local or remote HTTP endpoint with custom JSON template"
        }
    }
}

public struct DiscoveredModel: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var displayName: String
    public var detail: String?
    public var isLoaded: Bool
    public var isReasoning: Bool

    public init(
        id: String,
        displayName: String? = nil,
        detail: String? = nil,
        isLoaded: Bool = false,
        isReasoning: Bool? = nil
    ) {
        self.id = id
        self.displayName = displayName ?? id
        self.detail = detail
        self.isLoaded = isLoaded
        self.isReasoning = isReasoning ?? Self.inferReasoning(modelID: id)
    }

    public static func inferReasoning(modelID: String) -> Bool {
        let lower = modelID.lowercased()
        let markers = ["deepseek-r1", "qwq", "qwen3", "thinking", "reasoner", "o1-", "o3-", "o4-", "gpt-oss", "-r1"]
        return markers.contains { lower.contains($0) }
    }
}

public enum DetectedServerKind: String, Codable, Equatable, Sendable {
    case ollama = "Ollama"
    case lmStudio = "LM Studio"
    case llamaCpp = "llama.cpp"
    case mlxServer = "MLX Server"
    case openAICompatible = "OpenAI-Compatible"
    case anthropic = "Anthropic"
    case custom = "Custom Endpoint"
}

public struct HTTPHeaderField: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var key: String
    public var value: String

    public init(id: UUID = UUID(), key: String = "", value: String = "") {
        self.id = id
        self.key = key
        self.value = value
    }
}

public struct EndpointProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var protocolType: EndpointProtocol
    public var endpointURL: String
    public var model: String
    public var apiKey: String
    public var systemPrompt: String
    public var temperature: Double
    public var maxTokens: Int
    public var stream: Bool
    public var timeoutSeconds: Double
    public var extraHeaders: [HTTPHeaderField]
    public var customHTTPMethod: String
    public var customBodyTemplate: String
    public var customResponsePath: String
    public var cachedModels: [DiscoveredModel]
    public var detectedServerKind: DetectedServerKind?

    public static let defaultSystemPrompt =
        "Answer the user's question directly and concisely in a single response. Use clean Markdown only when it improves clarity."

    public init(
        id: UUID = UUID(),
        name: String,
        protocolType: EndpointProtocol = .openAICompatible,
        endpointURL: String,
        model: String,
        apiKey: String = "",
        systemPrompt: String = EndpointProfile.defaultSystemPrompt,
        temperature: Double = 0.3,
        maxTokens: Int = 1024,
        stream: Bool = true,
        timeoutSeconds: Double = 60,
        extraHeaders: [HTTPHeaderField] = [],
        customHTTPMethod: String = "POST",
        customBodyTemplate: String = "{\n  \"model\": \"{{model}}\",\n  \"prompt\": \"{{prompt}}\"\n}",
        customResponsePath: String = "response",
        cachedModels: [DiscoveredModel] = [],
        detectedServerKind: DetectedServerKind? = nil
    ) {
        self.id = id
        self.name = name
        self.protocolType = protocolType
        self.endpointURL = endpointURL
        self.model = model
        self.apiKey = apiKey
        self.systemPrompt = systemPrompt
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.stream = stream
        self.timeoutSeconds = timeoutSeconds
        self.extraHeaders = extraHeaders
        self.customHTTPMethod = customHTTPMethod
        self.customBodyTemplate = customBodyTemplate
        self.customResponsePath = customResponsePath
        self.cachedModels = cachedModels
        self.detectedServerKind = detectedServerKind
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, protocolType, endpointURL, model, apiKey, systemPrompt
        case temperature, maxTokens, stream, timeoutSeconds, extraHeaders
        case customHTTPMethod, customBodyTemplate, customResponsePath
        case cachedModels, detectedServerKind
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        protocolType = try c.decode(EndpointProtocol.self, forKey: .protocolType)
        endpointURL = try c.decode(String.self, forKey: .endpointURL)
        model = try c.decode(String.self, forKey: .model)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? Self.defaultSystemPrompt
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.3
        maxTokens = try c.decodeIfPresent(Int.self, forKey: .maxTokens) ?? 1024
        stream = try c.decodeIfPresent(Bool.self, forKey: .stream) ?? true
        timeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .timeoutSeconds) ?? 60
        extraHeaders = try c.decodeIfPresent([HTTPHeaderField].self, forKey: .extraHeaders) ?? []
        customHTTPMethod = try c.decodeIfPresent(String.self, forKey: .customHTTPMethod) ?? "POST"
        customBodyTemplate = try c.decodeIfPresent(String.self, forKey: .customBodyTemplate) ?? "{\n  \"model\": \"{{model}}\",\n  \"prompt\": \"{{prompt}}\"\n}"
        customResponsePath = try c.decodeIfPresent(String.self, forKey: .customResponsePath) ?? "response"
        cachedModels = try c.decodeIfPresent([DiscoveredModel].self, forKey: .cachedModels) ?? []
        detectedServerKind = try c.decodeIfPresent(DetectedServerKind.self, forKey: .detectedServerKind)
    }

    public static func defaultProfiles() -> [EndpointProfile] {
        [
            EndpointProfile(
                name: "Ollama (Local)",
                protocolType: .openAICompatible,
                endpointURL: "http://127.0.0.1:11434/v1/chat/completions",
                model: "llama3.2",
                apiKey: "",
                stream: true
            ),
            EndpointProfile(
                name: "LM Studio (Local)",
                protocolType: .openAICompatible,
                endpointURL: "http://127.0.0.1:1234/v1/chat/completions",
                model: "local-model",
                apiKey: "",
                stream: true
            ),
            EndpointProfile(
                name: "llama.cpp / MLX Server",
                protocolType: .openAICompatible,
                endpointURL: "http://127.0.0.1:8080/v1/chat/completions",
                model: "default",
                apiKey: "",
                stream: true
            ),
            EndpointProfile(
                name: "Custom Local Endpoint",
                protocolType: .customJSON,
                endpointURL: "http://127.0.0.1:8000/ask",
                model: "default",
                apiKey: "",
                stream: false,
                customHTTPMethod: "POST",
                customBodyTemplate: "{\n  \"model\": \"{{model}}\",\n  \"system\": \"{{system}}\",\n  \"prompt\": \"{{prompt}}\"\n}",
                customResponsePath: "answer"
            )
        ]
    }
}

public struct HotkeyShortcut: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    /// Default shortcut: ⌥Space (Option + Space)
    public static let defaultAsk = HotkeyShortcut(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(optionKey)
    )

    public var displayString: String {
        var parts = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { parts += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0 { parts += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { parts += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { parts += "⌘" }
        parts += Self.keyLabel(for: keyCode)
        return parts
    }

    public static func keyLabel(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Grave: return "`"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key(\(keyCode))"
        }
    }
}

public enum GlassStyleOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case regular
    case clear

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .regular: return "Liquid Glass (Standard)"
        case .clear: return "Liquid Glass (Ultra-Clear)"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var profiles: [EndpointProfile]
    public var selectedProfileID: UUID
    public var hotkey: HotkeyShortcut
    public var glassStyle: GlassStyleOption
    public var panelWidth: Double
    public var maxAnswerHeight: Double
    public var dismissOnClickOutside: Bool
    public var stripThinkingTags: Bool
    public var useWikipediaSearch: Bool

    public init(
        profiles: [EndpointProfile]? = nil,
        selectedProfileID: UUID? = nil,
        hotkey: HotkeyShortcut = .defaultAsk,
        glassStyle: GlassStyleOption = .regular,
        panelWidth: Double = 660,
        maxAnswerHeight: Double = 440,
        dismissOnClickOutside: Bool = true,
        stripThinkingTags: Bool = true,
        useWikipediaSearch: Bool = true
    ) {
        let initialProfiles = (profiles?.isEmpty == false) ? profiles! : EndpointProfile.defaultProfiles()
        self.profiles = initialProfiles
        if let selectedProfileID, initialProfiles.contains(where: { $0.id == selectedProfileID }) {
            self.selectedProfileID = selectedProfileID
        } else {
            self.selectedProfileID = initialProfiles[0].id
        }
        self.hotkey = hotkey
        self.glassStyle = glassStyle
        self.panelWidth = panelWidth
        self.maxAnswerHeight = maxAnswerHeight
        self.dismissOnClickOutside = dismissOnClickOutside
        self.stripThinkingTags = stripThinkingTags
        self.useWikipediaSearch = useWikipediaSearch
    }

    private enum CodingKeys: String, CodingKey {
        case profiles, selectedProfileID, hotkey
        case glassStyle, panelWidth, maxAnswerHeight, dismissOnClickOutside, stripThinkingTags
        case useWikipediaSearch
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedProfiles = try c.decodeIfPresent([EndpointProfile].self, forKey: .profiles) ?? EndpointProfile.defaultProfiles()
        self.profiles = decodedProfiles.isEmpty ? EndpointProfile.defaultProfiles() : decodedProfiles
        let decodedSelected = try c.decodeIfPresent(UUID.self, forKey: .selectedProfileID)
        if let decodedSelected, self.profiles.contains(where: { $0.id == decodedSelected }) {
            self.selectedProfileID = decodedSelected
        } else {
            self.selectedProfileID = self.profiles[0].id
        }
        self.hotkey = try c.decodeIfPresent(HotkeyShortcut.self, forKey: .hotkey) ?? .defaultAsk
        self.glassStyle = try c.decodeIfPresent(GlassStyleOption.self, forKey: .glassStyle) ?? .regular
        self.panelWidth = try c.decodeIfPresent(Double.self, forKey: .panelWidth) ?? 660
        self.maxAnswerHeight = try c.decodeIfPresent(Double.self, forKey: .maxAnswerHeight) ?? 440
        self.dismissOnClickOutside = try c.decodeIfPresent(Bool.self, forKey: .dismissOnClickOutside) ?? true
        self.stripThinkingTags = try c.decodeIfPresent(Bool.self, forKey: .stripThinkingTags) ?? true
        self.useWikipediaSearch = try c.decodeIfPresent(Bool.self, forKey: .useWikipediaSearch) ?? true
    }

    public var activeProfile: EndpointProfile {
        profiles.first(where: { $0.id == selectedProfileID }) ?? profiles[0]
    }
}
