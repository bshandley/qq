import Foundation

public struct WikipediaArticle: Identifiable, Equatable, Sendable {
    public var id: String { title }
    public let title: String
    public let extract: String
    public let url: URL?
    public let rank: Int

    public init(title: String, extract: String, url: URL?, rank: Int) {
        self.title = title
        self.extract = extract
        self.url = url
        self.rank = rank
    }
}

/// Performs a single, fast, zero-key Wikipedia search + lead-section extract lookup
/// to ground small/local AI models on factual or recent topics.
public final class WikipediaSearchService: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Cleans conversational phrasing so Wikipedia's search engine finds the most relevant article.
    public static func cleanQuery(from prompt: String) -> String? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Skip obvious code snippets or pure math expressions
        let codeSignals = ["```", "func ", "def ", "class ", "import ", "const ", "let ", "SELECT ", "=>", "{", "}"]
        if codeSignals.contains(where: { trimmed.contains($0) }) {
            return nil
        }
        let mathChars = CharacterSet(charactersIn: "0123456789+-*/^().= ")
        if trimmed.unicodeScalars.allSatisfy({ mathChars.contains($0) }) {
            return nil
        }

        // Strip common leading question phrases to improve Wikipedia title matching
        let prefixes = [
            "who is ", "who was ", "who are ", "who were ",
            "what is ", "what was ", "what are ", "what were ",
            "where is ", "where was ", "when was ", "when did ",
            "tell me about ", "explain ", "summarize ", "define ",
            "give me a summary of ", "can you explain ", "can you tell me about "
        ]
        var cleaned = trimmed
        let lower = cleaned.lowercased()
        for prefix in prefixes {
            if lower.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
                break
            }
        }

        cleaned = cleaned
            .trimmingCharacters(in: CharacterSet(charactersIn: "?!.\"' \t\n"))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Cap query length for MediaWiki search limits
        if cleaned.count > 200 {
            cleaned = String(cleaned.prefix(200))
        }
        return cleaned.isEmpty ? trimmed : cleaned
    }

    /// Fetches up to `limit` matching Wikipedia article intro extracts in one HTTP request.
    /// Fails softly (returns `[]`) when offline or if Wikipedia times out.
    public func search(prompt: String, limit: Int = 2, timeout: TimeInterval = 2.8) async -> [WikipediaArticle] {
        guard let query = Self.cleanQuery(from: prompt) else { return [] }

        var components = URLComponents(string: "https://en.wikipedia.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "generator", value: "search"),
            URLQueryItem(name: "gsrsearch", value: query),
            URLQueryItem(name: "gsrlimit", value: String(max(1, min(limit, 3)))),
            URLQueryItem(name: "prop", value: "extracts|info"),
            URLQueryItem(name: "exintro", value: "1"),
            URLQueryItem(name: "explaintext", value: "1"),
            URLQueryItem(name: "exchars", value: "1200"),
            URLQueryItem(name: "exlimit", value: "max"),
            URLQueryItem(name: "inprop", value: "url"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "utf8", value: "1")
        ]

        guard let url = components?.url else { return [] }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("qq-mac-app/1.0 (https://localhost; local one-shot Q&A)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return []
            }
            return Self.parseSearchResponse(data: data)
        } catch {
            return []
        }
    }

    public static func parseSearchResponse(data: Data) -> [WikipediaArticle] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let queryObj = root["query"] as? [String: Any],
              let pages = queryObj["pages"] as? [String: [String: Any]] else {
            return []
        }

        let articles: [WikipediaArticle] = pages.values.compactMap { page in
            guard let title = page["title"] as? String, !title.isEmpty else { return nil }
            let extract = (page["extract"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !extract.isEmpty else { return nil }
            let urlString = (page["fullurl"] as? String) ?? (page["canonicalurl"] as? String)
            let url = urlString.flatMap(URL.init(string:))
            let rank = (page["index"] as? Int) ?? 999
            return WikipediaArticle(title: title, extract: extract, url: url, rank: rank)
        }

        return articles.sorted { $0.rank < $1.rank }
    }

    /// Wraps the user's question with concise Wikipedia reference context for one-shot summarization.
    public static func buildGroundedPrompt(question: String, articles: [WikipediaArticle]) -> String {
        guard !articles.isEmpty else { return question }

        var contextParts: [String] = []
        var totalChars = 0
        let maxTotalChars = 2600

        for (idx, article) in articles.enumerated() {
            let remaining = maxTotalChars - totalChars
            guard remaining > 120 else { break }
            let snippet = article.extract.count > remaining
                ? String(article.extract.prefix(remaining)) + "…"
                : article.extract
            contextParts.append("[\(idx + 1)] \(article.title)\n\(snippet)")
            totalChars += snippet.count
        }

        guard !contextParts.isEmpty else { return question }

        return """
        Question: \(question)

        Reference excerpts from Wikipedia (use these to answer accurately and concisely; if they are not relevant to the question, answer from your own knowledge without mentioning Wikipedia):

        \(contextParts.joined(separator: "\n\n"))
        """
    }
}
