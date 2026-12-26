import AppKit
import SwiftUI

public struct SpotlightAskView: View {
    @Bindable public var viewModel: AskSessionViewModel
    public var onHeightChange: (CGFloat) -> Void

    @FocusState private var isInputFocused: Bool
    @State private var markdownContentHeight: CGFloat = 24

    public init(viewModel: AskSessionViewModel, onHeightChange: @escaping (CGFloat) -> Void) {
        self.viewModel = viewModel
        self.onHeightChange = onHeightChange
    }

    public var body: some View {
        VStack(spacing: 0) {
            inputBar

            if viewModel.hasResultArea {
                Divider()
                    .opacity(0.35)
                    .padding(.horizontal, 16)

                resultArea
            }
        }
        .frame(width: CGFloat(viewModel.settingsStore.settings.panelWidth))
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { proxy in
            ceil(proxy.size.height)
        } action: { newHeight in
            onHeightChange(newHeight)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: viewModel.focusTrigger) { _, _ in
            isInputFocused = true
        }
        .onChange(of: viewModel.answer) { _, newValue in
            if newValue.isEmpty {
                markdownContentHeight = 24
            }
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                isInputFocused = true
            }
        }
    }

    // MARK: - Top Spotlight Input Bar

    private var inputBar: some View {
        HStack(spacing: 12) {
            Text("qq")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .tracking(-0.8)
                .foregroundStyle(.secondary)
                .padding(.leading, 2)

            TextField("Ask a quick question…", text: $viewModel.question)
                .textFieldStyle(.plain)
                .font(.system(size: 19, weight: .regular))
                .focused($isInputFocused)
                .onSubmit {
                    viewModel.submitCurrentQuestion()
                }
                .onChange(of: viewModel.question) { _, newValue in
                    if !newValue.isEmpty && viewModel.errorMessage != nil {
                        viewModel.dismissError()
                    }
                }
                .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                if viewModel.isLoading {
                    Button {
                        viewModel.cancelRequest()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 21))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Stop generating")
                } else if !viewModel.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        viewModel.submitCurrentQuestion()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.tint)
                    }
                    .buttonStyle(.plain)
                    .help("Ask (Return)")
                }

                Button {
                    viewModel.onOpenSettings?()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("qq Settings (⌘,)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // MARK: - One-Shot Answer Area

    @ViewBuilder
    private var resultArea: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let aiErr = viewModel.errorMessage {
                errorBanner(aiErr)
            } else if viewModel.isLoading && viewModel.answer.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(
                        viewModel.isSearchingWikipedia
                            ? "Searching Wikipedia…"
                            : "Thinking with \(viewModel.activeProfile.model.isEmpty ? viewModel.activeProfile.name : viewModel.activeProfile.model)…"
                    )
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.vertical, 10)
            } else if !viewModel.answer.isEmpty {
                let maxH = CGFloat(viewModel.settingsStore.settings.maxAnswerHeight)
                let scrollHeight = min(max(32, markdownContentHeight), maxH)
                ScrollView {
                    MarkdownAnswerView(markdown: viewModel.answer)
                        .padding(.vertical, 4)
                        .padding(.trailing, 4)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            ceil(proxy.size.height)
                        } action: { newHeight in
                            if abs(newHeight - markdownContentHeight) >= 1 {
                                markdownContentHeight = newHeight
                            }
                        }
                }
                .frame(height: scrollHeight)
                .scrollIndicators(.automatic)
            }

            if !viewModel.answer.isEmpty || viewModel.isLoading {
                VStack(spacing: 10) {
                    Divider()
                        .opacity(0.25)
                    answerFooterBar
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 15))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)

                HStack(spacing: 10) {
                    Button("Open Settings") {
                        viewModel.onOpenSettings?()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Dismiss") {
                        viewModel.dismissError()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var answerFooterBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Circle()
                    .fill(viewModel.isLoading ? Color.accentColor : Color.green.opacity(0.85))
                    .frame(width: 6, height: 6)

                if viewModel.activeProfile.cachedModels.count > 1 {
                    Menu {
                        ForEach(viewModel.activeProfile.cachedModels) { model in
                            Button {
                                viewModel.selectModel(model.id)
                            } label: {
                                let prefix = model.isLoaded ? "● " : ""
                                let suffix = model.detail.map { " (\($0))" } ?? ""
                                if model.id == viewModel.activeProfile.model {
                                    Label("\(prefix)\(model.displayName)\(suffix)", systemImage: "checkmark")
                                } else {
                                    Text("\(prefix)\(model.displayName)\(suffix)")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(viewModel.activeProfile.name)
                                .font(.system(size: 11.5, weight: .medium))
                            Text("·")
                            Text(viewModel.activeProfile.model.isEmpty ? "Auto" : viewModel.activeProfile.model)
                                .font(.system(size: 11.5))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                } else {
                    Text(viewModel.activeProfile.name)
                        .font(.system(size: 11.5, weight: .medium))
                    if !viewModel.activeProfile.model.isEmpty {
                        Text("·")
                        Text(viewModel.activeProfile.model)
                            .font(.system(size: 11.5))
                    }
                }

                if let ms = viewModel.latencyMs {
                    Text("·")
                    Text(ms >= 1000 ? String(format: "%.1fs", Double(ms) / 1000.0) : "\(ms)ms")
                        .font(.system(size: 11.5, design: .monospaced))
                }

                if let firstSource = viewModel.wikipediaSources.first, let url = firstSource.url {
                    Text("·")
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "book.closed")
                                .font(.system(size: 10))
                            Text(firstSource.title)
                                .font(.system(size: 11.5))
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Open Wikipedia article: \(firstSource.title)")
                }
            }
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)

            Spacer()

            if !viewModel.answer.isEmpty {
                Button {
                    viewModel.copyAnswerToClipboard()
                } label: {
                    Label(
                        viewModel.copiedFeedback ? "Copied" : "Copy",
                        systemImage: viewModel.copiedFeedback ? "checkmark" : "doc.on.doc"
                    )
                    .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(viewModel.copiedFeedback ? .green : .secondary)
                .help("Copy answer to clipboard")
            }

            Button {
                viewModel.isPinned.toggle()
            } label: {
                Image(systemName: viewModel.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(viewModel.isPinned ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(viewModel.isPinned ? "Unpin window" : "Pin window on screen")

            Button {
                viewModel.prepareFreshQuestion()
                isInputFocused = true
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Clear for a new question")
        }
        .padding(.top, 2)
    }
}
