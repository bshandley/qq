import Foundation

public struct EndpointDetectionResult: Identifiable, Sendable {
    public var id: String { resolvedEndpointURL }
    public let reachable: Bool
    public let serverKind: DetectedServerKind
    public let recommendedProtocol: EndpointProtocol
    public let resolvedEndpointURL: String
    public let models: [DiscoveredModel]
    public let recommendedModelID: String?
    public let supportsStreaming: Bool
    public let summary: String
    public let errorMessage: String?

    public init(
        reachable: Bool,
        serverKind: DetectedServerKind,
        recommendedProtocol: EndpointProtocol,
        resolvedEndpointURL: String,
        models: [DiscoveredModel],
        recommendedModelID: String?,
        supportsStreaming: Bool,
        summary: String,
        errorMessage: String? = nil
    ) {
        self.reachable = reachable
        self.serverKind = serverKind
        self.recommendedProtocol = recommendedProtocol
        self.resolvedEndpointURL = resolvedEndpointURL
        self.models = models
        self.recommendedModelID = recommendedModelID
        self.supportsStreaming = supportsStreaming
        self.summary = summary
        self.errorMessage = errorMessage
    }
}

public final class EndpointInspector: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Main Auto-Detection Entry Point

    public func inspect(
        urlString: String,
        currentProtocol: EndpointProtocol,
        apiKey: String = "",
        extraHeaders: [HTTPHeaderField] = [],
        timeout: TimeInterval = 3.0
    ) async -> EndpointDetectionResult {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let baseInfo = Self.parseBaseComponents(from: trimmed) else {
            return EndpointDetectionResult(
                reachable: false,
                serverKind: .custom,
                recommendedProtocol: currentProtocol,
                resolvedEndpointURL: trimmed,
                models: [],
                recommendedModelID: nil,
                supportsStreaming: currentProtocol != .customJSON,
                summary: "Enter a valid URL (e.g. http://127.0.0.1:11434)",
                errorMessage: "Invalid URL"
            )
        }

        // Fast-path hint for Anthropic cloud
        if baseInfo.host.lowercased().contains("anthropic.com") {
            let models = await probeAnthropicModels(baseURL: baseInfo.originURL, apiKey: apiKey, extraHeaders: extraHeaders, timeout: timeout)
            let resolved = Self.buildURL(origin: baseInfo.originURL, path: "/v1/messages")
            return EndpointDetectionResult(
                reachable: !models.isEmpty || !apiKey.isEmpty,
                serverKind: .anthropic,
                recommendedProtocol: .anthropicMessages,
                resolvedEndpointURL: resolved,
                models: models,
                recommendedModelID: models.first?.id,
                supportsStreaming: true,
                summary: models.isEmpty
                    ? "Anthropic Messages endpoint detected"
                    : "Anthropic · \(models.count) model\(models.count == 1 ? "" : "s") available"
            )
        }

        // Probe local / OpenAI-compatible / Ollama / LM Studio / llama.cpp endpoints concurrently
        async let ollamaProbe = probeOllama(originURL: baseInfo.originURL, apiKey: apiKey, extraHeaders: extraHeaders, timeout: timeout)
        async let lmStudioProbe = probeLMStudioV0(originURL: baseInfo.originURL, apiKey: apiKey, extraHeaders: extraHeaders, timeout: timeout)
        async let openAIProbe = probeOpenAIModels(baseInfo: baseInfo, apiKey: apiKey, extraHeaders: extraHeaders, timeout: timeout)
        async let llamaCppProbe = probeLlamaCppProps(originURL: baseInfo.originURL, apiKey: apiKey, extraHeaders: extraHeaders, timeout: timeout)

        let (ollama, lmStudio, openAI, llamaCpp) = await (ollamaProbe, lmStudioProbe, openAIProbe, llamaCppProbe)

        // 1. Ollama detected (has /api/tags and optionally /api/ps for currently loaded models)
        if let ollama {
            let preferNative = currentProtocol == .ollamaNative || trimmed.contains("/api/chat") || trimmed.contains("/api/generate")
            let proto: EndpointProtocol = preferNative ? .ollamaNative : .openAICompatible
            let resolved: String
            if preferNative {
                resolved = trimmed.contains("/api/generate")
                    ? Self.buildURL(origin: baseInfo.originURL, path: "/api/generate")
                    : Self.buildURL(origin: baseInfo.originURL, path: "/api/chat")
            } else {
                resolved = Self.buildURL(origin: baseInfo.originURL, path: "/v1/chat/completions")
            }

            let loadedCount = ollama.models.filter(\.isLoaded).count
            let summary = loadedCount > 0
                ? "Ollama detected · \(ollama.models.count) model\(ollama.models.count == 1 ? "" : "s") (\(loadedCount) loaded)"
                : "Ollama detected · \(ollama.models.count) model\(ollama.models.count == 1 ? "" : "s")"

            return EndpointDetectionResult(
                reachable: true,
                serverKind: .ollama,
                recommendedProtocol: proto,
                resolvedEndpointURL: resolved,
                models: ollama.models,
                recommendedModelID: ollama.models.first(where: \.isLoaded)?.id ?? ollama.models.first?.id,
                supportsStreaming: true,
                summary: summary
            )
        }

        // 2. LM Studio detected (supports rich /api/v0/models with loaded state + quantization!)
        if let lmStudio, !lmStudio.isEmpty {
            let resolved = Self.buildURL(origin: baseInfo.originURL, path: "/v1/chat/completions")
            let loadedCount = lmStudio.filter(\.isLoaded).count
            let summary = loadedCount > 0
                ? "LM Studio detected · \(lmStudio.count) model\(lmStudio.count == 1 ? "" : "s") (\(loadedCount) loaded)"
                : "LM Studio detected · \(lmStudio.count) model\(lmStudio.count == 1 ? "" : "s")"

            return EndpointDetectionResult(
                reachable: true,
                serverKind: .lmStudio,
                recommendedProtocol: .openAICompatible,
                resolvedEndpointURL: resolved,
                models: lmStudio,
                recommendedModelID: lmStudio.first(where: \.isLoaded)?.id ?? lmStudio.first?.id,
                supportsStreaming: true,
                summary: summary
            )
        }

        // 3. llama.cpp server detected (may also expose /v1/models)
        if let llamaCpp {
            var models = openAI?.models ?? []
            if models.isEmpty, let alias = llamaCpp.modelName, !alias.isEmpty {
                models = [DiscoveredModel(id: alias, displayName: alias, detail: llamaCpp.detail, isLoaded: true)]
            } else if !models.isEmpty {
                models = models.enumerated().map { idx, m in
                    var copy = m
                    if idx == 0 { copy.isLoaded = true }
                    return copy
                }
            }
            let resolved = Self.buildURL(origin: baseInfo.originURL, path: "/v1/chat/completions")
            return EndpointDetectionResult(
                reachable: true,
                serverKind: .llamaCpp,
                recommendedProtocol: .openAICompatible,
                resolvedEndpointURL: resolved,
                models: models,
                recommendedModelID: models.first?.id,
                supportsStreaming: true,
                summary: "llama.cpp server detected · \(models.first?.displayName ?? "ready")"
            )
        }

        // 4. Generic OpenAI-Compatible server (/v1/models or /models)
        if let openAI {
            let resolved = Self.resolveOpenAIChatURL(from: trimmed, baseInfo: baseInfo, usedRootModelsPath: openAI.usedRootModelsPath)
            let kind = openAI.inferredKind
            let count = openAI.models.count
            return EndpointDetectionResult(
                reachable: true,
                serverKind: kind,
                recommendedProtocol: .openAICompatible,
                resolvedEndpointURL: resolved,
                models: openAI.models,
                recommendedModelID: openAI.models.first(where: \.isLoaded)?.id ?? openAI.models.first?.id,
                supportsStreaming: true,
                summary: count > 0
                    ? "\(kind.rawValue) detected · \(count) model\(count == 1 ? "" : "s")"
                    : "\(kind.rawValue) detected (no models reported)"
            )
        }

        return EndpointDetectionResult(
            reachable: false,
            serverKind: currentProtocol == .customJSON ? .custom : .openAICompatible,
            recommendedProtocol: currentProtocol,
            resolvedEndpointURL: trimmed,
            models: [],
            recommendedModelID: nil,
            supportsStreaming: currentProtocol != .customJSON,
            summary: "No model catalog detected at \(baseInfo.host):\(baseInfo.portDescription)",
            errorMessage: "Server did not respond to /v1/models or /api/tags. If this is a custom endpoint, you can still configure it manually."
        )
    }

    // MARK: - Scan Common Local AI Ports

    public func scanLocalServers() async -> [EndpointDetectionResult] {
        let candidates: [(String, EndpointProtocol)] = [
            ("http://127.0.0.1:11434", .openAICompatible), // Ollama
            ("http://127.0.0.1:1234", .openAICompatible),  // LM Studio
            ("http://127.0.0.1:8080", .openAICompatible),  // llama.cpp / MLX
            ("http://127.0.0.1:8000", .openAICompatible),  // vLLM / MLX / OpenAI-compat
            ("http://127.0.0.1:1337", .openAICompatible),  // Jan
            ("http://127.0.0.1:11435", .openAICompatible)  // Alternate local port
        ]

        return await withTaskGroup(of: EndpointDetectionResult?.self) { group in
            for (url, proto) in candidates {
                group.addTask {
                    let result = await self.inspect(urlString: url, currentProtocol: proto, timeout: 1.2)
                    return result.reachable ? result : nil
                }
            }

            var found: [EndpointDetectionResult] = []
            for await item in group {
                if let item { found.append(item) }
            }
            return found.sorted { $0.resolvedEndpointURL < $1.resolvedEndpointURL }
        }
    }

    // MARK: - Individual Probes

    private struct OllamaProbeResult: Sendable {
        let models: [DiscoveredModel]
    }

    private func probeOllama(
        originURL: URL,
        apiKey: String,
        extraHeaders: [HTTPHeaderField],
        timeout: TimeInterval
    ) async -> OllamaProbeResult? {
        guard let tagsURL = URL(string: Self.buildURL(origin: originURL, path: "/api/tags")) else { return nil }
        guard let (tagsData, status) = await performGET(url: tagsURL, apiKey: apiKey, extraHeaders: extraHeaders, timeout: timeout),
              (200...299).contains(status) else {
            return nil
        }

        // Optionally fetch /api/ps to highlight models actively loaded in memory
        var loadedNames = Set<String>()
        if let psURL = URL(string: Self.buildURL(origin: originURL, path: "/api/ps")),
           let (psData, psStatus) = await performGET(url: psURL, apiKey: apiKey, extraHeaders: extraHeaders, timeout: min(timeout, 1.5)),
           (200...299).contains(psStatus) {
            loadedNames = Self.parseOllamaRunningNames(data: psData)
        }

        guard let models = Self.parseOllamaTagsJSON(data: tagsData, loadedNames: loadedNames) else {
            return nil
        }
        return OllamaProbeResult(models: models)
    }

    private func probeLMStudioV0(
        originURL: URL,
        apiKey: String,
        extraHeaders: [HTTPHeaderField],
        timeout: TimeInterval
    ) async -> [DiscoveredModel]? {
        guard let url = URL(string: Self.buildURL(origin: originURL, path: "/api/v0/models")) else { return nil }
        guard let (data, status) = await performGET(url: url, apiKey: apiKey, extraHeaders: extraHeaders, timeout: timeout),
              (200...299).contains(status) else {
            return nil
        }
        return Self.parseLMStudioV0ModelsJSON(data: data)
    }

    private struct OpenAIProbeResult: Sendable {
        let models: [DiscoveredModel]
        let inferredKind: DetectedServerKind
        let usedRootModelsPath: Bool
    }

    private func probeOpenAIModels(
        baseInfo: BaseURLInfo,
        apiKey: String,
        extraHeaders: [HTTPHeaderField],
        timeout: TimeInterval
    ) async -> OpenAIProbeResult? {
        let prefix = baseInfo.v1PrefixPath
        let candidates: [(String, Bool)] = [
            (Self.buildURL(origin: baseInfo.originURL, path: prefix + "/v1/models"), false),
            (Self.buildURL(origin: baseInfo.originURL, path: "/models"), true)
        ]

        for (candidateString, isRoot) in candidates {
            guard let url = URL(string: candidateString),
                  let (data, status) = await performGET(url: url, apiKey: apiKey, extraHeaders: extraHeaders, timeout: timeout),
                  (200...299).contains(status) else {
                continue
            }
            let parsed = Self.parseOpenAIModelsJSON(data: data)
            if parsed.isValid {
                return OpenAIProbeResult(
                    models: parsed.models,
                    inferredKind: parsed.inferredKind,
                    usedRootModelsPath: isRoot
                )
            }
        }
        return nil
    }

    private struct LlamaCppProbeResult: Sendable {
        let modelName: String?
        let detail: String?
    }

    private func probeLlamaCppProps(
        originURL: URL,
        apiKey: String,
        extraHeaders: [HTTPHeaderField],
        timeout: TimeInterval
    ) async -> LlamaCppProbeResult? {
        guard let url = URL(string: Self.buildURL(origin: originURL, path: "/props")) else { return nil }
        guard let (data, status) = await performGET(url: url, apiKey: apiKey, extraHeaders: extraHeaders, timeout: timeout),
              (200...299).contains(status),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        // llama-server /props returns default_generation_settings or model_path / model_alias
        let hasLlamaFields = obj["default_generation_settings"] != nil || obj["total_slots"] != nil || obj["model_path"] != nil
        guard hasLlamaFields else { return nil }

        let alias = (obj["model_alias"] as? String)
            ?? ((obj["model_path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent })
            ?? ((obj["default_generation_settings"] as? [String: Any])?["model"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }

        var detailParts: [String] = []
        if let nCtx = (obj["default_generation_settings"] as? [String: Any])?["n_ctx"] as? Int {
            detailParts.append("\(nCtx) ctx")
        }
        return LlamaCppProbeResult(
            modelName: alias,
            detail: detailParts.isEmpty ? nil : detailParts.joined(separator: " · ")
        )
    }

    private func probeAnthropicModels(
        baseURL: URL,
        apiKey: String,
        extraHeaders: [HTTPHeaderField],
        timeout: TimeInterval
    ) async -> [DiscoveredModel] {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let url = URL(string: Self.buildURL(origin: baseURL, path: "/v1/models")) else {
            return []
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        for h in extraHeaders where !h.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue(h.value, forHTTPHeaderField: h.key)
        }
        guard let (data, resp) = try? await session.data(for: request),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return []
        }
        return Self.parseOpenAIModelsJSON(data: data).models
    }

    private func performGET(
        url: URL,
        apiKey: String,
        extraHeaders: [HTTPHeaderField],
        timeout: TimeInterval
    ) async -> (Data, Int)? {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        for header in extraHeaders where !header.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue(header.value, forHTTPHeaderField: header.key)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            return (data, http.statusCode)
        } catch {
            return nil
        }
    }

    // MARK: - Pure Parsers (Unit-Testable)

    public static func parseOllamaRunningNames(data: Data) -> Set<String> {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = obj["models"] as? [[String: Any]] else {
            return []
        }
        return Set(models.compactMap { ($0["name"] as? String) ?? ($0["model"] as? String) })
    }

    public static func parseOllamaTagsJSON(data: Data, loadedNames: Set<String> = []) -> [DiscoveredModel]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawModels = obj["models"] as? [[String: Any]] else {
            return nil
        }

        let mapped: [DiscoveredModel] = rawModels.compactMap { item in
            guard let id = (item["name"] as? String) ?? (item["model"] as? String), !id.isEmpty else {
                return nil
            }
            var parts: [String] = []
            if let details = item["details"] as? [String: Any] {
                if let size = details["parameter_size"] as? String, !size.isEmpty {
                    parts.append(size)
                }
                if let quant = details["quantization_level"] as? String, !quant.isEmpty {
                    parts.append(quant)
                }
            }
            let loaded = loadedNames.contains(id)
            return DiscoveredModel(
                id: id,
                displayName: id,
                detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
                isLoaded: loaded
            )
        }

        return sortModels(mapped)
    }

    public static func parseLMStudioV0ModelsJSON(data: Data) -> [DiscoveredModel]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawModels = obj["data"] as? [[String: Any]] else {
            return nil
        }

        let mapped: [DiscoveredModel] = rawModels.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            // Skip embedding-only models when picking a Q&A model
            if let type = (item["type"] as? String)?.lowercased(), type == "embeddings" {
                return nil
            }
            let state = (item["state"] as? String)?.lowercased() ?? ""
            let isLoaded = state == "loaded"
            var parts: [String] = []
            if let quant = item["quantization"] as? String, !quant.isEmpty {
                parts.append(quant)
            }
            if let ctx = item["max_context_length"] as? Int, ctx > 0 {
                parts.append("\(ctx / 1000)k ctx")
            }
            return DiscoveredModel(
                id: id,
                displayName: id,
                detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
                isLoaded: isLoaded
            )
        }

        return mapped.isEmpty ? nil : sortModels(mapped)
    }

    public static func parseOpenAIModelsJSON(data: Data) -> (isValid: Bool, models: [DiscoveredModel], inferredKind: DetectedServerKind) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawArray = obj["data"] as? [[String: Any]] else {
            return (false, [], .openAICompatible)
        }

        var inferred: DetectedServerKind = .openAICompatible
        let models: [DiscoveredModel] = rawArray.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            let ownedBy = (item["owned_by"] as? String)?.lowercased() ?? ""
            if ownedBy.contains("llamacpp") {
                inferred = .llamaCpp
            } else if ownedBy.contains("mlx") {
                inferred = .mlxServer
            } else if ownedBy.contains("organization_owner") && id.contains("/") {
                // Common in LM Studio
                inferred = .lmStudio
            }
            let displayName = (item["display_name"] as? String) ?? id
            return DiscoveredModel(id: id, displayName: displayName)
        }

        return (true, sortModels(models), inferred)
    }

    private static func sortModels(_ models: [DiscoveredModel]) -> [DiscoveredModel] {
        var seen = Set<String>()
        let unique = models.filter { seen.insert($0.id).inserted }
        return unique.sorted { a, b in
            if a.isLoaded != b.isLoaded { return a.isLoaded && !b.isLoaded }
            return a.id.localizedCaseInsensitiveCompare(b.id) == .orderedAscending
        }
    }

    // MARK: - URL Helpers

    private struct BaseURLInfo: Sendable {
        let originURL: URL
        let host: String
        let portDescription: String
        let v1PrefixPath: String
    }

    private static func parseBaseComponents(from raw: String) -> BaseURLInfo? {
        var normalized = raw
        if !normalized.contains("://") {
            normalized = "http://" + normalized
        }
        guard let comps = URLComponents(string: normalized),
              let scheme = comps.scheme,
              let host = comps.host, !host.isEmpty else {
            return nil
        }

        var originComps = URLComponents()
        originComps.scheme = scheme
        originComps.host = host
        originComps.port = comps.port
        guard let originURL = originComps.url else { return nil }

        let portDesc = comps.port.map(String.init) ?? (scheme == "https" ? "443" : "80")

        // Preserve any reverse-proxy prefix before `/v1` (e.g. `http://host/openai/v1/chat/completions` -> `/openai`)
        var prefix = ""
        if let range = comps.path.range(of: "/v1") {
            prefix = String(comps.path[..<range.lowerBound])
        }

        return BaseURLInfo(originURL: originURL, host: host, portDescription: portDesc, v1PrefixPath: prefix)
    }

    private static func buildURL(origin: URL, path: String) -> String {
        var comps = URLComponents(url: origin, resolvingAgainstBaseURL: false) ?? URLComponents()
        comps.path = path.hasPrefix("/") ? path : "/" + path
        return comps.url?.absoluteString ?? (origin.absoluteString + path)
    }

    private static func resolveOpenAIChatURL(from original: String, baseInfo: BaseURLInfo, usedRootModelsPath: Bool) -> String {
        if original.contains("/chat/completions") || original.contains("/completions") || original.contains("/responses") {
            return original
        }
        if usedRootModelsPath {
            return Self.buildURL(origin: baseInfo.originURL, path: "/v1/chat/completions")
        }
        return Self.buildURL(origin: baseInfo.originURL, path: baseInfo.v1PrefixPath + "/v1/chat/completions")
    }
}
