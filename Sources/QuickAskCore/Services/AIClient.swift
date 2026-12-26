import Foundation

public enum AIClientError: LocalizedError, Sendable {
    case invalidURL(String)
    case httpError(statusCode: Int, body: String)
    case emptyResponse
    case invalidResponseFormat(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Invalid endpoint URL: \(raw)"
        case .httpError(let code, let body):
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "Endpoint returned HTTP \(code)."
            }
            let snippet = trimmed.count > 280 ? String(trimmed.prefix(280)) + "…" : trimmed
            return "HTTP \(code): \(snippet)"
        case .emptyResponse:
            return "The endpoint returned an empty response."
        case .invalidResponseFormat(let detail):
            return "Could not parse response: \(detail)"
        }
    }
}

public struct EndpointTestResult: Sendable {
    public let success: Bool
    public let latencyMs: Int
    public let preview: String
}

public final class AIClient: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - URL Normalization Helpers

    public static func resolvedEndpointURL(for profile: EndpointProfile) throws -> URL {
        let raw = profile.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, var components = URLComponents(string: raw), components.scheme != nil, components.host != nil else {
            throw AIClientError.invalidURL(raw)
        }

        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch profile.protocolType {
        case .openAICompatible:
            if path.isEmpty {
                components.path = "/v1/chat/completions"
            } else if path == "v1" {
                components.path = "/v1/chat/completions"
            }
        case .ollamaNative:
            if path.isEmpty {
                components.path = "/api/chat"
            }
        case .anthropicMessages:
            if path.isEmpty || path == "v1" {
                components.path = "/v1/messages"
            }
        case .customJSON:
            break
        }

        guard let finalURL = components.url else {
            throw AIClientError.invalidURL(raw)
        }
        return finalURL
    }

    public static func modelsDiscoveryURL(for profile: EndpointProfile) -> URL? {
        let raw = profile.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: raw), components.scheme != nil, components.host != nil else {
            return nil
        }
        components.query = nil
        components.fragment = nil

        switch profile.protocolType {
        case .openAICompatible:
            if components.path.contains("/v1/") {
                if let range = components.path.range(of: "/v1/") {
                    let prefix = String(components.path[..<range.lowerBound])
                    components.path = prefix + "/v1/models"
                }
            } else if components.path.hasSuffix("/v1") {
                components.path += "/models"
            } else {
                components.path = "/v1/models"
            }
            return components.url
        case .ollamaNative:
            components.path = "/api/tags"
            return components.url
        case .anthropicMessages, .customJSON:
            return nil
        }
    }

    // MARK: - Build Request

    public static func buildRequest(
        prompt: String,
        profile: EndpointProfile,
        streamOverride: Bool? = nil
    ) throws -> URLRequest {
        let url = try resolvedEndpointURL(for: profile)
        let shouldStream = streamOverride ?? (profile.stream && profile.protocolType != .customJSON)

        var request = URLRequest(url: url)
        request.timeoutInterval = max(5, profile.timeoutSeconds)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(shouldStream ? "text/event-stream, application/json" : "application/json", forHTTPHeaderField: "Accept")

        let trimmedKey = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        switch profile.protocolType {
        case .openAICompatible:
            request.httpMethod = "POST"
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            var messages: [[String: String]] = []
            let sys = profile.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sys.isEmpty {
                messages.append(["role": "system", "content": sys])
            }
            messages.append(["role": "user", "content": prompt])

            var payload: [String: Any] = [
                "model": profile.model,
                "messages": messages,
                "temperature": profile.temperature,
                "stream": shouldStream
            ]
            if profile.maxTokens > 0 {
                payload["max_tokens"] = profile.maxTokens
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        case .ollamaNative:
            request.httpMethod = "POST"
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            let isGenerate = url.path.lowercased().contains("/generate")
            var payload: [String: Any]
            if isGenerate {
                payload = [
                    "model": profile.model,
                    "prompt": prompt,
                    "stream": shouldStream
                ]
                let sys = profile.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                if !sys.isEmpty {
                    payload["system"] = sys
                }
            } else {
                var messages: [[String: String]] = []
                let sys = profile.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                if !sys.isEmpty {
                    messages.append(["role": "system", "content": sys])
                }
                messages.append(["role": "user", "content": prompt])
                payload = [
                    "model": profile.model,
                    "messages": messages,
                    "stream": shouldStream
                ]
            }
            var options: [String: Any] = ["temperature": profile.temperature]
            if profile.maxTokens > 0 {
                options["num_predict"] = profile.maxTokens
            }
            payload["options"] = options
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        case .anthropicMessages:
            request.httpMethod = "POST"
            if !trimmedKey.isEmpty {
                request.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            var payload: [String: Any] = [
                "model": profile.model,
                "max_tokens": max(1, profile.maxTokens),
                "temperature": profile.temperature,
                "stream": shouldStream,
                "messages": [
                    ["role": "user", "content": prompt]
                ]
            ]
            let sys = profile.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sys.isEmpty {
                payload["system"] = sys
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        case .customJSON:
            let method = profile.customHTTPMethod.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            request.httpMethod = method.isEmpty ? "POST" : method
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            if request.httpMethod != "GET" && request.httpMethod != "HEAD" {
                let rendered = JSONPathExtractor.renderTemplate(
                    profile.customBodyTemplate,
                    prompt: prompt,
                    system: profile.systemPrompt,
                    model: profile.model
                )
                request.httpBody = Data(rendered.utf8)
            }
        }

        // Apply extra custom headers last so user overrides always win
        for header in profile.extraHeaders {
            let k = header.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !k.isEmpty else { continue }
            request.setValue(header.value, forHTTPHeaderField: k)
        }

        return request
    }

    // MARK: - Single-Shot Query (Streaming + Non-Streaming)

    public func ask(
        prompt: String,
        profile: EndpointProfile,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let shouldStream = profile.stream && profile.protocolType != .customJSON
        let request = try Self.buildRequest(prompt: prompt, profile: profile, streamOverride: shouldStream)

        if shouldStream {
            return try await performStreamingRequest(request, profile: profile, onPartial: onPartial)
        } else {
            let answer = try await performNonStreamingRequest(request, profile: profile)
            onPartial(answer)
            return answer
        }
    }

    private func performNonStreamingRequest(
        _ request: URLRequest,
        profile: EndpointProfile
    ) async throws -> String {
        let (data, response) = try await session.data(for: request)
        try validateHTTPResponse(response, data: data)
        return try Self.parseNonStreamingResponse(data: data, profile: profile)
    }

    private func performStreamingRequest(
        _ request: URLRequest,
        profile: EndpointProfile,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let (bytes, response) = try await session.bytes(for: request)

        guard let http = response as? HTTPURLResponse else {
            throw AIClientError.invalidResponseFormat("No HTTP response received.")
        }

        if !(200...299).contains(http.statusCode) {
            var errorBody = Data()
            for try await byte in bytes {
                errorBody.append(byte)
                if errorBody.count > 4096 { break }
            }
            let bodyText = String(data: errorBody, encoding: .utf8) ?? ""
            throw AIClientError.httpError(statusCode: http.statusCode, body: bodyText)
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        // Some servers ignore stream:true and return a single JSON object.
        if profile.protocolType != .ollamaNative && contentType.contains("application/json") && !contentType.contains("event-stream") {
            var fullData = Data()
            for try await byte in bytes {
                fullData.append(byte)
            }
            let parsed = try Self.parseNonStreamingResponse(data: fullData, profile: profile)
            onPartial(parsed)
            return parsed
        }

        var accumulated = ""
        var rawLines: [String] = []

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            rawLines.append(trimmed)

            if let chunk = Self.extractStreamDelta(line: trimmed, protocolType: profile.protocolType) {
                if !chunk.isEmpty {
                    accumulated += chunk
                    onPartial(accumulated)
                }
            }
        }

        if accumulated.isEmpty, !rawLines.isEmpty {
            // Fallback: maybe the server returned a single JSON payload despite stream:true
            let joined = rawLines.joined(separator: "\n")
            if let fallbackData = joined.data(using: .utf8),
               let parsed = try? Self.parseNonStreamingResponse(data: fallbackData, profile: profile),
               !parsed.isEmpty {
                onPartial(parsed)
                return parsed
            }
        }

        if accumulated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AIClientError.emptyResponse
        }

        return accumulated
    }

    // MARK: - Response Parsing

    public static func extractStreamDelta(line: String, protocolType: EndpointProtocol) -> String? {
        switch protocolType {
        case .openAICompatible:
            let payloadString: String
            if line.hasPrefix("data:") {
                payloadString = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("{") {
                payloadString = line
            } else {
                return nil
            }
            if payloadString == "[DONE]" { return nil }
            guard let data = payloadString.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            if let choices = obj["choices"] as? [[String: Any]], let first = choices.first {
                if let delta = first["delta"] as? [String: Any], let content = delta["content"] as? String {
                    return content
                }
                if let text = first["text"] as? String {
                    return text
                }
                if let message = first["message"] as? [String: Any], let content = message["content"] as? String {
                    return content
                }
            }
            return nil

        case .ollamaNative:
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            if let message = obj["message"] as? [String: Any], let content = message["content"] as? String {
                return content
            }
            if let responseText = obj["response"] as? String {
                return responseText
            }
            return nil

        case .anthropicMessages:
            guard line.hasPrefix("data:") else { return nil }
            let payloadString = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard let data = payloadString.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            if let type = obj["type"] as? String, type == "content_block_delta",
               let delta = obj["delta"] as? [String: Any],
               let text = delta["text"] as? String {
                return text
            }
            return nil

        case .customJSON:
            return nil
        }
    }

    public static func parseNonStreamingResponse(data: Data, profile: EndpointProfile) throws -> String {
        switch profile.protocolType {
        case .openAICompatible:
            let candidatePaths = [
                "choices.0.message.content",
                "choices.0.text",
                "output_text",
                "response",
                "content"
            ]
            for path in candidatePaths {
                if let value = JSONPathExtractor.extractString(from: data, path: path), !value.isEmpty {
                    return value
                }
            }
            throw AIClientError.invalidResponseFormat("Expected choices[0].message.content in OpenAI-compatible response.")

        case .ollamaNative:
            for path in ["message.content", "response"] {
                if let value = JSONPathExtractor.extractString(from: data, path: path), !value.isEmpty {
                    return value
                }
            }
            throw AIClientError.invalidResponseFormat("Expected message.content or response in Ollama response.")

        case .anthropicMessages:
            if let value = JSONPathExtractor.extractString(from: data, path: "content.0.text"), !value.isEmpty {
                return value
            }
            throw AIClientError.invalidResponseFormat("Expected content[0].text in Anthropic response.")

        case .customJSON:
            let path = profile.customResponsePath.trimmingCharacters(in: .whitespacesAndNewlines)
            if path.isEmpty {
                guard let raw = String(data: data, encoding: .utf8), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw AIClientError.emptyResponse
                }
                return raw
            }
            if let extracted = JSONPathExtractor.extractString(from: data, path: path), !extracted.isEmpty {
                return extracted
            }
            // Fallback to raw text if response wasn't JSON
            if let raw = String(data: data, encoding: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) == nil,
               !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return raw
            }
            throw AIClientError.invalidResponseFormat("JSON path '\(path)' was not found in the response.")
        }
    }

    // MARK: - Model Discovery & Connection Test

    public func fetchModels(for profile: EndpointProfile) async throws -> [String] {
        guard let url = Self.modelsDiscoveryURL(for: profile) else {
            return []
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        let trimmedKey = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        for header in profile.extraHeaders where !header.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue(header.value, forHTTPHeaderField: header.key)
        }

        let (data, response) = try await session.data(for: request)
        try validateHTTPResponse(response, data: data)

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var models: [String] = []
        if let dataArray = obj["data"] as? [[String: Any]] {
            models = dataArray.compactMap { $0["id"] as? String }
        } else if let ollamaModels = obj["models"] as? [[String: Any]] {
            models = ollamaModels.compactMap { $0["name"] as? String ?? $0["model"] as? String }
        }
        return Array(Set(models)).sorted()
    }

    public func testConnection(for profile: EndpointProfile) async -> EndpointTestResult {
        let start = Date()
        do {
            var testProfile = profile
            testProfile.maxTokens = min(max(profile.maxTokens, 16), 64)
            testProfile.timeoutSeconds = min(profile.timeoutSeconds, 20)
            let reply = try await ask(
                prompt: "Reply with just the word: Ready",
                profile: testProfile,
                onPartial: { _ in }
            )
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            let cleaned = JSONPathExtractor.stripThinkingBlocks(from: reply)
            let preview = cleaned.isEmpty ? reply : cleaned
            return EndpointTestResult(
                success: true,
                latencyMs: elapsed,
                preview: String(preview.prefix(140))
            )
        } catch {
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            return EndpointTestResult(
                success: false,
                latencyMs: elapsed,
                preview: error.localizedDescription
            )
        }
    }

    private func validateHTTPResponse(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw AIClientError.invalidResponseFormat("No HTTP response received.")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AIClientError.httpError(statusCode: http.statusCode, body: body)
        }
    }
}
