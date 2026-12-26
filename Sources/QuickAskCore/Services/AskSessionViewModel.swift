import AppKit
import Foundation
import Observation

@MainActor
@Observable
public final class AskSessionViewModel {
    public var question: String = ""
    public var submittedQuestion: String = ""
    public var answer: String = ""
    public var isLoading: Bool = false
    public var isSearchingWikipedia: Bool = false
    public var wikipediaSources: [WikipediaArticle] = []
    public var errorMessage: String?
    public var latencyMs: Int?
    public var isPinned: Bool = false
    public var copiedFeedback: Bool = false
    public var focusTrigger: UUID = UUID()

    public let settingsStore: SettingsStore
    private let aiClient: AIClient
    private let inspector: EndpointInspector
    private let wikipediaService: WikipediaSearchService

    private var activeRequestTask: Task<Void, Never>?
    private var copiedResetTask: Task<Void, Never>?
    private var backgroundRefreshTask: Task<Void, Never>?

    public var onRequestDismiss: (() -> Void)?
    public var onOpenSettings: (() -> Void)?

    public init(
        settingsStore: SettingsStore,
        aiClient: AIClient = AIClient(),
        inspector: EndpointInspector = EndpointInspector(),
        wikipediaService: WikipediaSearchService = WikipediaSearchService()
    ) {
        self.settingsStore = settingsStore
        self.aiClient = aiClient
        self.inspector = inspector
        self.wikipediaService = wikipediaService
    }

    public var hasResultArea: Bool {
        isLoading || !answer.isEmpty || errorMessage != nil
    }

    public var activeProfile: EndpointProfile {
        settingsStore.activeProfile
    }

    public func refreshActiveEndpointModelsInBackground() {
        backgroundRefreshTask?.cancel()
        let profile = settingsStore.activeProfile
        guard profile.protocolType != .customJSON else { return }

        backgroundRefreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.inspector.inspect(
                urlString: profile.endpointURL,
                currentProtocol: profile.protocolType,
                apiKey: profile.apiKey,
                extraHeaders: profile.extraHeaders,
                timeout: 1.5
            )
            guard !Task.isCancelled, result.reachable else { return }
            guard var current = self.settingsStore.settings.profiles.first(where: { $0.id == profile.id }) else { return }

            var changed = false
            if current.detectedServerKind != result.serverKind {
                current.detectedServerKind = result.serverKind
                changed = true
            }
            if !result.models.isEmpty && current.cachedModels != result.models {
                current.cachedModels = result.models
                changed = true
            }

            let servedIDs = Set(result.models.map(\.id))
            let currentModel = current.model.trimmingCharacters(in: .whitespacesAndNewlines)
            if let recommended = result.recommendedModelID,
               !servedIDs.isEmpty,
               (currentModel.isEmpty || !servedIDs.contains(currentModel)) {
                current.model = recommended
                changed = true
            }

            if changed {
                self.settingsStore.updateProfile(current)
            }
        }
    }

    public func selectModel(_ modelID: String) {
        var profile = settingsStore.activeProfile
        guard profile.model != modelID else { return }
        profile.model = modelID
        settingsStore.updateProfile(profile)
    }

    // MARK: - Fresh One-Shot Reset

    public func prepareFreshQuestion() {
        resetForFreshQuestion()
        focusTrigger = UUID()
    }

    public func dismissError() {
        errorMessage = nil
    }

    public func resetForFreshQuestion() {
        cancelRequest()
        question = ""
        submittedQuestion = ""
        answer = ""
        wikipediaSources = []
        errorMessage = nil
        latencyMs = nil
        copiedFeedback = false
    }

    public func stopEverythingForDismiss() {
        cancelRequest()
        errorMessage = nil
    }

    // MARK: - One-Shot Submission

    public func submitCurrentQuestion() {
        let prompt = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        cancelRequest()

        submittedQuestion = prompt
        answer = ""
        wikipediaSources = []
        errorMessage = nil
        latencyMs = nil
        isLoading = true

        var profile = settingsStore.activeProfile
        let stripThinking = settingsStore.settings.stripThinkingTags
        let useWikipedia = settingsStore.settings.useWikipediaSearch
        let startTime = Date()
        let client = self.aiClient
        let inspector = self.inspector
        let wiki = self.wikipediaService

        let onPartial: @Sendable (String) -> Void = { [weak self] partial in
            let formatted = stripThinking
                ? JSONPathExtractor.stripThinkingBlocks(from: partial)
                : partial
            Task { @MainActor [weak self] in
                guard let self, self.isLoading else { return }
                self.answer = formatted
            }
        }

        activeRequestTask = Task { [weak self] in
            do {
                let placeholders: Set<String> = ["", "local-model", "default"]
                if profile.protocolType != .customJSON,
                   placeholders.contains(profile.model.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    let detected = await inspector.inspect(
                        urlString: profile.endpointURL,
                        currentProtocol: profile.protocolType,
                        apiKey: profile.apiKey,
                        extraHeaders: profile.extraHeaders,
                        timeout: 2.0
                    )
                    if detected.reachable, let autoModel = detected.recommendedModelID {
                        profile.model = autoModel
                        profile.cachedModels = detected.models
                        profile.detectedServerKind = detected.serverKind
                        let updatedProfile = profile
                        await MainActor.run { [weak self] in
                            self?.settingsStore.updateProfile(updatedProfile)
                        }
                    }
                }

                var finalPrompt = prompt
                if useWikipedia {
                    await MainActor.run { [weak self] in
                        self?.isSearchingWikipedia = true
                    }
                    let articles = await wiki.search(prompt: prompt)
                    try Task.checkCancellation()
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.isSearchingWikipedia = false
                        self.wikipediaSources = articles
                    }
                    if !articles.isEmpty {
                        finalPrompt = WikipediaSearchService.buildGroundedPrompt(question: prompt, articles: articles)
                    }
                }

                let finalRaw = try await client.ask(prompt: finalPrompt, profile: profile, onPartial: onPartial)

                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    let cleaned = stripThinking
                        ? JSONPathExtractor.stripThinkingBlocks(from: finalRaw)
                        : finalRaw
                    self.answer = cleaned.isEmpty ? finalRaw.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
                    self.latencyMs = Int(Date().timeIntervalSince(startTime) * 1000)
                    self.isLoading = false
                    self.isSearchingWikipedia = false
                    self.activeRequestTask = nil
                }
            } catch is CancellationError {
                await MainActor.run { [weak self] in
                    self?.isLoading = false
                    self?.isSearchingWikipedia = false
                    self?.activeRequestTask = nil
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isLoading = false
                    self.isSearchingWikipedia = false
                    self.errorMessage = error.localizedDescription
                    self.activeRequestTask = nil
                }
            }
        }
    }

    public func cancelRequest() {
        activeRequestTask?.cancel()
        activeRequestTask = nil
        isLoading = false
        isSearchingWikipedia = false
    }

    public func copyAnswerToClipboard() {
        guard !answer.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answer, forType: .string)
        copiedFeedback = true
        copiedResetTask?.cancel()
        copiedResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.copiedFeedback = false
        }
    }
}
