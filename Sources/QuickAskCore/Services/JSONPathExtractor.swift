import Foundation

public enum JSONPathExtractor {
    /// Extracts a string value from a JSON object using dot-notation with optional integer array indices.
    /// Examples: `"choices.0.message.content"`, `"response"`, `"content.0.text"`.
    public static func extractString(from data: Data, path: String) -> String? {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedPath.isEmpty {
            return String(data: data, encoding: .utf8)
        }

        guard let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }

        return extractString(fromObject: root, path: trimmedPath)
    }

    public static func extractString(fromObject root: Any, path: String) -> String? {
        let components = path.split(separator: ".").map(String.init)
        var current: Any = root

        for component in components {
            if let dict = current as? [String: Any], let next = dict[component] {
                current = next
            } else if let array = current as? [Any], let idx = Int(component), array.indices.contains(idx) {
                current = array[idx]
            } else {
                return nil
            }
        }

        if let str = current as? String {
            return str
        }
        if let num = current as? NSNumber {
            return num.stringValue
        }
        if JSONSerialization.isValidJSONObject(current),
           let serialized = try? JSONSerialization.data(withJSONObject: current, options: [.prettyPrinted]),
           let str = String(data: serialized, encoding: .utf8) {
            return str
        }
        return nil
    }

    /// Safely escapes a string for insertion inside a JSON string literal (without outer quotes).
    public static func escapeForJSONString(_ value: String) -> String {
        guard let encoded = try? JSONEncoder().encode(value),
              let quoted = String(data: encoded, encoding: .utf8),
              quoted.count >= 2 else {
            return value
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\r")
                .replacingOccurrences(of: "\t", with: "\\t")
        }
        return String(quoted.dropFirst().dropLast())
    }

    /// Replaces `{{prompt}}`, `{{system}}`, and `{{model}}` with JSON-escaped values.
    public static func renderTemplate(
        _ template: String,
        prompt: String,
        system: String,
        model: String
    ) -> String {
        template
            .replacingOccurrences(of: "{{prompt}}", with: escapeForJSONString(prompt))
            .replacingOccurrences(of: "{{system}}", with: escapeForJSONString(system))
            .replacingOccurrences(of: "{{model}}", with: escapeForJSONString(model))
    }

    /// Removes `<think>...</think>` reasoning blocks emitted by local reasoning models (DeepSeek-R1, QwQ, Qwen3, etc.).
    /// While streaming, if an opening `<think>` has no closing `</think>` yet, hides the in-progress reasoning block.
    public static func stripThinkingBlocks(from text: String) -> String {
        var result = text
        while let startRange = result.range(of: "<think>", options: .caseInsensitive) {
            if let endRange = result.range(of: "</think>", options: .caseInsensitive, range: startRange.upperBound..<result.endIndex) {
                result.removeSubrange(startRange.lowerBound..<endRange.upperBound)
            } else {
                // Still inside an unclosed <think> block during streaming
                result.removeSubrange(startRange.lowerBound..<result.endIndex)
                break
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
