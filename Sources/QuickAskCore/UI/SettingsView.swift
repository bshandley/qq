import AppKit
import SwiftUI

public struct SettingsView: View {
    @Bindable public var settingsStore: SettingsStore
    private let aiClient = AIClient()
    private let inspector = EndpointInspector()

    @State private var selectedProfileID: UUID
    @State private var isDetecting = false
    @State private var detectionResult: EndpointDetectionResult?
    @State private var urlDebounceTask: Task<Void, Never>?

    @State private var isScanningLocal = false
    @State private var scannedServers: [EndpointDetectionResult] = []
    @State private var showScanSheet = false

    @State private var isTestingEndpoint = false
    @State private var testResult: EndpointTestResult?

    public init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
        self._selectedProfileID = State(initialValue: settingsStore.settings.selectedProfileID)
    }

    public var body: some View {
        TabView {
            endpointsTab
                .tabItem {
                    Label("Endpoints", systemImage: "server.rack")
                }

            shortcutTab
                .tabItem {
                    Label("Shortcut", systemImage: "command")
                }

            appearanceTab
                .tabItem {
                    Label("Appearance", systemImage: "sparkles")
                }
        }
        .frame(width: 770, height: 590)
        .onChange(of: settingsStore.settings.selectedProfileID) { _, newValue in
            selectedProfileID = newValue
        }
        .sheet(isPresented: $showScanSheet) {
            localServerScanSheet
        }
    }

    // MARK: - Endpoints Tab

    private var endpointsTab: some View {
        HSplitView {
            // Left Sidebar: Saved Endpoint Profiles + Local Server Scanner
            VStack(spacing: 0) {
                List(selection: $selectedProfileID) {
                    ForEach(settingsStore.settings.profiles) { profile in
                        HStack(spacing: 8) {
                            Image(systemName: profile.id == settingsStore.settings.selectedProfileID ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(profile.id == settingsStore.settings.selectedProfileID ? Color.accentColor : Color.secondary.opacity(0.45))
                                .font(.system(size: 13))
                                .onTapGesture {
                                    settingsStore.selectProfile(profile.id)
                                }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                Text(profileSubtitle(profile))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(profile.id)
                    }
                }
                .listStyle(.sidebar)

                Divider()

                HStack(spacing: 6) {
                    Button {
                        let newProfile = EndpointProfile(
                            name: "Local Endpoint",
                            protocolType: .openAICompatible,
                            endpointURL: "http://127.0.0.1:11434",
                            model: ""
                        )
                        settingsStore.addProfile(newProfile)
                        selectedProfileID = newProfile.id
                        detectEndpoint(for: newProfile.id, autoApplyProtocol: true)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("Add Endpoint Profile")

                    Button {
                        if let current = selectedProfile {
                            settingsStore.duplicateProfile(current)
                            selectedProfileID = settingsStore.settings.selectedProfileID
                        }
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Duplicate Profile")

                    Button {
                        settingsStore.deleteProfile(id: selectedProfileID)
                        selectedProfileID = settingsStore.settings.selectedProfileID
                    } label: {
                        Image(systemName: "minus")
                    }
                    .buttonStyle(.borderless)
                    .disabled(settingsStore.settings.profiles.count <= 1)
                    .help("Delete Profile")

                    Spacer()

                    Button {
                        startLocalScan()
                    } label: {
                        Label("Scan Local", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Scan common local AI ports (Ollama, LM Studio, llama.cpp, MLX, Jan)")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
            .frame(minWidth: 215, idealWidth: 230, maxWidth: 260)

            // Right Detail Editor
            if let binding = profileBinding(for: selectedProfileID) {
                profileEditor(profile: binding)
            } else {
                Text("Select an endpoint profile")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: selectedProfileID) { _, newID in
            settingsStore.selectProfile(newID)
            detectionResult = nil
            testResult = nil
            detectEndpoint(for: newID, autoApplyProtocol: false)
        }
        .onAppear {
            detectEndpoint(for: selectedProfileID, autoApplyProtocol: false)
        }
    }

    private func profileSubtitle(_ profile: EndpointProfile) -> String {
        if let kind = profile.detectedServerKind {
            return profile.model.isEmpty ? kind.rawValue : "\(kind.rawValue) · \(profile.model)"
        }
        return profile.protocolType.displayName
    }

    private var selectedProfile: EndpointProfile? {
        settingsStore.settings.profiles.first(where: { $0.id == selectedProfileID })
    }

    private func profileBinding(for id: UUID) -> Binding<EndpointProfile>? {
        guard let idx = settingsStore.settings.profiles.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        return $settingsStore.settings.profiles[idx]
    }

    private func profileEditor(profile: Binding<EndpointProfile>) -> some View {
        ScrollView {
            Form {
                Section("Profile") {
                    TextField("Name", text: profile.name)

                    Picker("API Format", selection: profile.protocolType) {
                        ForEach(EndpointProtocol.allCases) { proto in
                            Text(proto.displayName).tag(proto)
                        }
                    }
                    Text(profile.wrappedValue.protocolType.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Connection & Auto-Detection") {
                    HStack(spacing: 8) {
                        TextField("Endpoint URL (e.g. http://127.0.0.1:11434)", text: profile.endpointURL)
                            .font(.system(.body, design: .monospaced))
                            .onChange(of: profile.wrappedValue.endpointURL) { _, _ in
                                scheduleAutoDetect(profileID: profile.wrappedValue.id)
                            }

                        Button {
                            detectEndpoint(for: profile.wrappedValue.id, autoApplyProtocol: true)
                        } label: {
                            if isDetecting {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Detect", systemImage: "sparkle.magnifyingglass")
                            }
                        }
                        .disabled(isDetecting)
                        .help("Auto-detect server type, API format, and served models")
                    }

                    // Live Detection Banner
                    if let result = detectionResult {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: result.reachable ? "checkmark.circle.fill" : "info.circle.fill")
                                    .foregroundStyle(result.reachable ? .green : .orange)
                                Text(result.summary)
                                    .font(.caption)
                                    .foregroundStyle(result.reachable ? Color.primary : Color.secondary)
                                Spacer()
                            }

                            if result.reachable,
                               result.recommendedProtocol != profile.wrappedValue.protocolType {
                                HStack(spacing: 8) {
                                    Text("This server speaks \(result.recommendedProtocol.displayName).")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Button("Switch to \(result.recommendedProtocol.displayName)") {
                                        var updated = profile.wrappedValue
                                        updated.protocolType = result.recommendedProtocol
                                        updated.endpointURL = result.resolvedEndpointURL
                                        updated.stream = result.supportsStreaming
                                        settingsStore.updateProfile(updated)
                                    }
                                    .controlSize(.mini)
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    if let resolved = try? AIClient.resolvedEndpointURL(for: profile.wrappedValue),
                       resolved.absoluteString != profile.wrappedValue.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines) {
                        Text("Resolved URL: \(resolved.absoluteString)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    // Model ID + Served Models Picker
                    TextField("Model ID (leave blank to auto-pick loaded model)", text: profile.model)
                        .font(.system(.body, design: .monospaced))

                    let models = detectionResult?.models.isEmpty == false
                        ? (detectionResult?.models ?? [])
                        : profile.wrappedValue.cachedModels

                    if !models.isEmpty {
                        Picker("Served Models (\(models.count))", selection: profile.model) {
                            ForEach(models) { model in
                                Text(modelPickerLabel(model)).tag(model.id)
                            }
                        }

                        if let activeModel = models.first(where: { $0.id == profile.wrappedValue.model }) {
                            HStack(spacing: 8) {
                                if activeModel.isLoaded {
                                    Label("Loaded in memory", systemImage: "bolt.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                }
                                if let detail = activeModel.detail {
                                    Text(detail)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                if activeModel.isReasoning {
                                    Label("Reasoning model (<think> auto-handled)", systemImage: "brain")
                                        .font(.caption2)
                                        .foregroundStyle(.purple)
                                }
                            }
                        }
                    }

                    SecureField("API Key (optional for local AI)", text: profile.apiKey)
                }

                if profile.wrappedValue.protocolType == .customJSON {
                    Section("Custom HTTP / JSON Mapping") {
                        Picker("HTTP Method", selection: profile.customHTTPMethod) {
                            Text("POST").tag("POST")
                            Text("PUT").tag("PUT")
                            Text("GET").tag("GET")
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Request Body Template (supports {{prompt}}, {{system}}, {{model}})")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextEditor(text: profile.customBodyTemplate)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(height: 92)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                                )
                        }

                        TextField("Response JSON Path (e.g. choices.0.message.content, or blank for raw text)", text: profile.customResponsePath)
                            .font(.system(.body, design: .monospaced))
                    }
                }

                Section("One-Shot Behavior") {
                    if profile.wrappedValue.protocolType != .customJSON {
                        Toggle("Stream response tokens live", isOn: profile.stream)
                    }

                    Toggle("Hide <think> reasoning tags (for DeepSeek / Qwen / R1 models)", isOn: $settingsStore.settings.stripThinkingTags)

                    VStack(alignment: .leading, spacing: 3) {
                        Toggle("Search Wikipedia for factual context (summarized by your model)", isOn: $settingsStore.settings.useWikipediaSearch)
                            .toggleStyle(.checkbox)
                        Text("Runs a single fast Wikipedia lookup before asking your model. Automatically skipped for code, math, or when offline.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Text("Temperature")
                        Slider(value: profile.temperature, in: 0.0...1.5, step: 0.05)
                        Text(String(format: "%.2f", profile.wrappedValue.temperature))
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 40, alignment: .trailing)
                    }

                    HStack {
                        Text("Max Tokens")
                        Spacer()
                        TextField("1024", value: profile.maxTokens, format: .number)
                            .frame(width: 80)
                            .multilineTextAlignment(.trailing)
                    }

                    HStack {
                        Text("Timeout (sec)")
                        Spacer()
                        TextField("60", value: profile.timeoutSeconds, format: .number)
                            .frame(width: 80)
                            .multilineTextAlignment(.trailing)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("System Prompt")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: profile.systemPrompt)
                            .font(.system(size: 12.5))
                            .frame(height: 64)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                            )
                    }
                }

                Section("Extra HTTP Headers") {
                    ForEach(profile.extraHeaders) { $header in
                        HStack(spacing: 8) {
                            TextField("Header Name", text: $header.key)
                                .font(.system(.body, design: .monospaced))
                            TextField("Value", text: $header.value)
                                .font(.system(.body, design: .monospaced))
                            Button {
                                profile.wrappedValue.extraHeaders.removeAll { $0.id == header.id }
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    Button("Add Header") {
                        profile.wrappedValue.extraHeaders.append(HTTPHeaderField())
                    }
                    .controlSize(.small)
                }

                Section("Test Endpoint") {
                    HStack(spacing: 12) {
                        Button {
                            runEndpointTest(for: profile.wrappedValue)
                        } label: {
                            if isTestingEndpoint {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("Testing…")
                                }
                            } else {
                                Label("Send Test Question", systemImage: "bolt.horizontal.fill")
                            }
                        }
                        .disabled(isTestingEndpoint)

                        if let result = testResult {
                            HStack(spacing: 6) {
                                Image(systemName: result.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(result.success ? .green : .red)
                                Text(result.success ? "\(result.latencyMs)ms — \(result.preview)" : result.preview)
                                    .font(.caption)
                                    .foregroundStyle(result.success ? Color.secondary : Color.red)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .padding(.bottom, 12)
        }
    }

    private func modelPickerLabel(_ model: DiscoveredModel) -> String {
        var label = model.displayName
        var tags: [String] = []
        if model.isLoaded { tags.append("Loaded") }
        if let detail = model.detail, !detail.isEmpty { tags.append(detail) }
        if model.isReasoning { tags.append("Reasoning") }
        if !tags.isEmpty {
            label += "  (\(tags.joined(separator: " · ")))"
        }
        return label
    }

    // MARK: - Auto-Detection Logic

    private func scheduleAutoDetect(profileID: UUID) {
        urlDebounceTask?.cancel()
        urlDebounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            detectEndpoint(for: profileID, autoApplyProtocol: false)
        }
    }

    private func detectEndpoint(for profileID: UUID, autoApplyProtocol: Bool) {
        guard let profile = settingsStore.settings.profiles.first(where: { $0.id == profileID }) else { return }
        isDetecting = true
        let url = profile.endpointURL
        let proto = profile.protocolType
        let key = profile.apiKey
        let headers = profile.extraHeaders

        Task { @MainActor in
            let result = await inspector.inspect(
                urlString: url,
                currentProtocol: proto,
                apiKey: key,
                extraHeaders: headers
            )
            // Ensure user hasn't switched away while probing
            guard selectedProfileID == profileID,
                  var latest = settingsStore.settings.profiles.first(where: { $0.id == profileID }) else {
                isDetecting = false
                return
            }

            detectionResult = result
            isDetecting = false

            guard result.reachable else { return }

            var changed = false
            if latest.detectedServerKind != result.serverKind {
                latest.detectedServerKind = result.serverKind
                changed = true
            }
            if latest.cachedModels != result.models && !result.models.isEmpty {
                latest.cachedModels = result.models
                changed = true
            }

            // React automatically to detected protocol when explicitly requested or when URL is a bare host:port
            let isBareOrigin = !latest.endpointURL.contains("/v1/") && !latest.endpointURL.contains("/api/")
            if (autoApplyProtocol || isBareOrigin) && latest.protocolType != result.recommendedProtocol {
                latest.protocolType = result.recommendedProtocol
                latest.stream = result.supportsStreaming
                changed = true
            }

            // Automatically select a valid served model if current model is blank, placeholder, or not served
            let placeholders: Set<String> = ["", "local-model", "default", "llama3.2"]
            let currentModel = latest.model.trimmingCharacters(in: .whitespacesAndNewlines)
            let servedIDs = Set(result.models.map(\.id))
            if let recommended = result.recommendedModelID,
               !servedIDs.contains(currentModel),
               (placeholders.contains(currentModel) || !servedIDs.isEmpty) {
                latest.model = recommended
                changed = true
            }

            if changed {
                settingsStore.updateProfile(latest)
            }
        }
    }

    // MARK: - Local Server Scanner Sheet

    private func startLocalScan() {
        showScanSheet = true
        isScanningLocal = true
        scannedServers = []
        Task { @MainActor in
            let found = await inspector.scanLocalServers()
            scannedServers = found
            isScanningLocal = false
        }
    }

    private var localServerScanSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local AI Servers")
                        .font(.headline)
                    Text("Scans localhost ports for Ollama, LM Studio, llama.cpp, MLX, vLLM, and Jan.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isScanningLocal {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Rescan") {
                        startLocalScan()
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            if isScanningLocal {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Scanning local ports…")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 140)
            } else if scannedServers.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text("No running local AI servers found")
                        .font(.subheadline.weight(.medium))
                    Text("Start Ollama, LM Studio, llama-server, or MLX LM server and click Rescan — or enter any custom URL directly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(scannedServers) { server in
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(server.serverKind.rawValue)
                                        .font(.system(size: 13.5, weight: .semibold))
                                    Text(server.resolvedEndpointURL)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Text(server.summary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Use Server") {
                                    applyScannedServer(server)
                                    showScanSheet = false
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .frame(maxHeight: 240)
            }

            HStack {
                Spacer()
                Button("Close") {
                    showScanSheet = false
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 480)
    }

    private func applyScannedServer(_ server: EndpointDetectionResult) {
        // Update an existing profile pointing to the same URL if present, otherwise add a new one
        if var existing = settingsStore.settings.profiles.first(where: {
            $0.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines) == server.resolvedEndpointURL
        }) {
            existing.protocolType = server.recommendedProtocol
            existing.detectedServerKind = server.serverKind
            existing.cachedModels = server.models
            existing.stream = server.supportsStreaming
            if let model = server.recommendedModelID {
                existing.model = model
            }
            settingsStore.updateProfile(existing)
            settingsStore.selectProfile(existing.id)
            selectedProfileID = existing.id
            detectionResult = server
        } else {
            let created = EndpointProfile(
                name: "\(server.serverKind.rawValue) (Local)",
                protocolType: server.recommendedProtocol,
                endpointURL: server.resolvedEndpointURL,
                model: server.recommendedModelID ?? "",
                stream: server.supportsStreaming,
                cachedModels: server.models,
                detectedServerKind: server.serverKind
            )
            settingsStore.addProfile(created)
            selectedProfileID = created.id
            detectionResult = server
        }
    }

    private func runEndpointTest(for profile: EndpointProfile) {
        isTestingEndpoint = true
        testResult = nil
        Task {
            let result = await aiClient.testConnection(for: profile)
            testResult = result
            isTestingEndpoint = false
        }
    }

    // MARK: - Shortcut Tab

    private var shortcutTab: some View {
        ScrollView {
            Form {
                Section("Global Shortcut (Spotlight-Style)") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Open qq")
                            Text("Summons the floating bar from anywhere on your Mac")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        ShortcutRecorderButton(shortcut: $settingsStore.settings.hotkey)
                    }

                    HStack {
                        Spacer()
                        Button("Reset to Default (⌥Space)") {
                            settingsStore.settings.hotkey = .defaultAsk
                        }
                        .controlSize(.small)
                    }
                }
            }
            .formStyle(.grouped)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Appearance Tab

    private var appearanceTab: some View {
        ScrollView {
            Form {
                Section("macOS Liquid Glass") {
                    Picker("Glass Material", selection: $settingsStore.settings.glassStyle) {
                        ForEach(GlassStyleOption.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    HStack {
                        Text("Panel Width")
                        Slider(value: $settingsStore.settings.panelWidth, in: 520...860, step: 10)
                        Text("\(Int(settingsStore.settings.panelWidth)) pt")
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 56, alignment: .trailing)
                    }

                    HStack {
                        Text("Max Answer Height")
                        Slider(value: $settingsStore.settings.maxAnswerHeight, in: 260...640, step: 20)
                        Text("\(Int(settingsStore.settings.maxAnswerHeight)) pt")
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 56, alignment: .trailing)
                    }
                }

                Section("Window Behavior") {
                    Toggle("Dismiss automatically when clicking outside", isOn: $settingsStore.settings.dismissOnClickOutside)
                }

                Section("Configuration File") {
                    HStack {
                        Text(settingsStore.fileURL.path)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([settingsStore.fileURL])
                        }
                        .controlSize(.small)
                    }
                }
            }
            .formStyle(.grouped)
            .padding(.bottom, 12)
        }
    }
}
