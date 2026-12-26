import Foundation
import Testing
@testable import QuickAskCore

@Suite("qq Core Tests")
struct QuickAskTests {
    @Test("OpenAI-compatible URL normalization")
    func testOpenAIURLResolution() throws {
        let baseOnly = EndpointProfile(name: "Test", protocolType: .openAICompatible, endpointURL: "http://127.0.0.1:11434", model: "llama3.2")
        #expect(try AIClient.resolvedEndpointURL(for: baseOnly).absoluteString == "http://127.0.0.1:11434/v1/chat/completions")

        let v1Only = EndpointProfile(name: "Test", protocolType: .openAICompatible, endpointURL: "http://127.0.0.1:1234/v1", model: "local")
        #expect(try AIClient.resolvedEndpointURL(for: v1Only).absoluteString == "http://127.0.0.1:1234/v1/chat/completions")

        let full = EndpointProfile(name: "Test", protocolType: .openAICompatible, endpointURL: "http://127.0.0.1:8080/custom/chat", model: "local")
        #expect(try AIClient.resolvedEndpointURL(for: full).absoluteString == "http://127.0.0.1:8080/custom/chat")
    }

    @Test("JSON path extraction and template escaping")
    func testJSONPathAndTemplate() throws {
        let json = """
        {"choices":[{"message":{"content":"42 is the answer."}}],"meta":{"tokens":5}}
        """.data(using: .utf8)!
        #expect(JSONPathExtractor.extractString(from: json, path: "choices.0.message.content") == "42 is the answer.")
        #expect(JSONPathExtractor.extractString(from: json, path: "meta.tokens") == "5")

        let rendered = JSONPathExtractor.renderTemplate(
            "{\"q\": \"{{prompt}}\", \"m\": \"{{model}}\"}",
            prompt: "What is \"Swift\"?\nExplain briefly.",
            system: "",
            model: "qwen2.5"
        )
        let parsed = try JSONSerialization.jsonObject(with: Data(rendered.utf8)) as? [String: String]
        #expect(parsed?["q"] == "What is \"Swift\"?\nExplain briefly.")
        #expect(parsed?["m"] == "qwen2.5")
    }

    @Test("Stream delta parsing across OpenAI, Ollama, and Anthropic")
    func testStreamDeltaExtraction() {
        let openAILine = #"data: {"choices":[{"delta":{"content":"Hello"}}]}"#
        #expect(AIClient.extractStreamDelta(line: openAILine, protocolType: .openAICompatible) == "Hello")
        #expect(AIClient.extractStreamDelta(line: "data: [DONE]", protocolType: .openAICompatible) == nil)

        let ollamaChat = #"{"message":{"role":"assistant","content":" world"},"done":false}"#
        #expect(AIClient.extractStreamDelta(line: ollamaChat, protocolType: .ollamaNative) == " world")

        let ollamaGen = #"{"response":"!","done":false}"#
        #expect(AIClient.extractStreamDelta(line: ollamaGen, protocolType: .ollamaNative) == "!")

        let anthropic = #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}"#
        #expect(AIClient.extractStreamDelta(line: anthropic, protocolType: .anthropicMessages) == "Hi")
    }

    @Test("Strip <think> reasoning blocks (complete and streaming)")
    func testStripThinkingBlocks() {
        let full = "<think>Let me calculate 2+2...</think>\n\n4"
        #expect(JSONPathExtractor.stripThinkingBlocks(from: full) == "4")

        let partial = "<think>Still thinking..."
        #expect(JSONPathExtractor.stripThinkingBlocks(from: partial) == "")
    }

    @Test("Default shortcut is Option+Space and SettingsStore persists cleanly")
    @MainActor
    func testSettingsStorePersistence() throws {
        #expect(HotkeyShortcut.defaultAsk.displayString == "⌥Space")

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("qq-test-\(UUID().uuidString)")
        let fileURL = tempDir.appendingPathComponent("settings.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SettingsStore(fileURL: fileURL)
        #expect(store.settings.hotkey == .defaultAsk)
        store.settings.glassStyle = .clear

        let reloaded = SettingsStore(fileURL: fileURL)
        #expect(reloaded.settings.glassStyle == .clear)
        #expect(reloaded.settings.hotkey == .defaultAsk)
    }

    @Test("Ollama tags & running models detection prioritizes loaded models")
    func testOllamaDetectionParsing() {
        let tagsJSON = """
        {
          "models": [
            {"name": "llama3.2:latest", "details": {"parameter_size": "3B", "quantization_level": "Q4_K_M"}},
            {"name": "deepseek-r1:8b", "details": {"parameter_size": "8B", "quantization_level": "Q4_K_M"}}
          ]
        }
        """.data(using: .utf8)!

        let psJSON = """
        {"models": [{"name": "deepseek-r1:8b"}]}
        """.data(using: .utf8)!

        let loaded = EndpointInspector.parseOllamaRunningNames(data: psJSON)
        #expect(loaded == ["deepseek-r1:8b"])

        let models = EndpointInspector.parseOllamaTagsJSON(data: tagsJSON, loadedNames: loaded)
        #expect(models?.count == 2)
        #expect(models?.first?.id == "deepseek-r1:8b")
        #expect(models?.first?.isLoaded == true)
        #expect(models?.first?.isReasoning == true)
        #expect(models?.first?.detail == "8B · Q4_K_M")
    }

    @Test("LM Studio v0 models parser skips embeddings and sorts loaded first")
    func testLMStudioDetectionParsing() {
        let json = """
        {
          "data": [
            {"id": "text-embedding-nomic", "type": "embeddings", "state": "loaded"},
            {"id": "qwen2.5-7b-instruct", "type": "llm", "state": "not-loaded", "quantization": "Q4_K_M", "max_context_length": 32768},
            {"id": "qwen3-14b", "type": "llm", "state": "loaded", "quantization": "Q8_0", "max_context_length": 40960}
          ]
        }
        """.data(using: .utf8)!

        let models = EndpointInspector.parseLMStudioV0ModelsJSON(data: json)
        #expect(models?.count == 2)
        #expect(models?.first?.id == "qwen3-14b")
        #expect(models?.first?.isLoaded == true)
        #expect(models?.first?.isReasoning == true)
        #expect(models?.first?.detail == "Q8_0 · 40k ctx")
    }

    @Test("OpenAI /v1/models parser infers llama.cpp and MLX servers")
    func testOpenAIModelsKindInference() {
        let llamaJSON = #"{"data":[{"id":"qwen2.5-7b.gguf","owned_by":"llamacpp"}]}"#.data(using: .utf8)!
        let llamaParsed = EndpointInspector.parseOpenAIModelsJSON(data: llamaJSON)
        #expect(llamaParsed.isValid)
        #expect(llamaParsed.inferredKind == .llamaCpp)
        #expect(llamaParsed.models.first?.id == "qwen2.5-7b.gguf")

        let mlxJSON = #"{"data":[{"id":"mlx-community/Qwen2.5-7B-4bit","owned_by":"mlx"}]}"#.data(using: .utf8)!
        let mlxParsed = EndpointInspector.parseOpenAIModelsJSON(data: mlxJSON)
        #expect(mlxParsed.isValid)
        #expect(mlxParsed.inferredKind == .mlxServer)
    }

    @Test("Dismissing errors and preparing fresh question resets result area")
    @MainActor
    func testDismissAndResetClearsErrors() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("qq-err-test-\(UUID().uuidString)")
        let store = SettingsStore(fileURL: tempDir.appendingPathComponent("settings.json"))
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let vm = AskSessionViewModel(settingsStore: store)
        vm.errorMessage = "Endpoint unreachable"
        #expect(vm.hasResultArea == true)

        vm.dismissError()
        #expect(vm.errorMessage == nil)
        #expect(vm.hasResultArea == false)

        vm.errorMessage = "Another error"
        vm.prepareFreshQuestion()
        #expect(vm.errorMessage == nil)
        #expect(vm.hasResultArea == false)
    }

    @Test("Markdown parser handles headings, lists, blockquotes, tables, and code blocks")
    func testMarkdownBlockParsing() {
        let md = """
        ## Summary
        Here is a quick overview:
        - First bullet
          continued line
          - Nested bullet
        1. Step one
        2. Step two
        > Important note
        | Key | Value |
        | --- | --- |
        | OS | macOS |
        ---
        ```swift
        let x = 1
        ```
        """

        let blocks = MarkdownAnswerView.parseBlocks(md)
        #expect(blocks.count == 8)
        #expect(blocks[0].kind == .heading(level: 2, text: "Summary"))
        #expect(blocks[1].kind == .paragraph("Here is a quick overview:"))
        if case .unorderedList(let bullets) = blocks[2].kind {
            #expect(bullets.count == 2)
            #expect(bullets[0].text == "First bullet continued line")
            #expect(bullets[1].indentLevel == 1)
        } else {
            Issue.record("Expected unorderedList")
        }
        if case .orderedList(let steps) = blocks[3].kind {
            #expect(steps.count == 2)
            #expect(steps[0].marker == "1.")
        } else {
            Issue.record("Expected orderedList")
        }
        #expect(blocks[4].kind == .blockquote("Important note"))
        #expect(blocks[5].kind == .table(headers: ["Key", "Value"], rows: [["OS", "macOS"]]))
        #expect(blocks[6].kind == .divider)
        #expect(blocks[7].kind == .code(language: "swift", content: "let x = 1"))
    }

    @Test("Wikipedia query cleaning, JSON parsing, and grounded prompt construction")
    func testWikipediaService() {
        #expect(WikipediaSearchService.cleanQuery(from: "Who is Ada Lovelace?") == "Ada Lovelace")
        #expect(WikipediaSearchService.cleanQuery(from: "Explain the Kardashev scale") == "the Kardashev scale")
        #expect(WikipediaSearchService.cleanQuery(from: "2 + 2 * 5") == nil)
        #expect(WikipediaSearchService.cleanQuery(from: "func hello() { print(1) }") == nil)

        let json = """
        {
          "query": {
            "pages": {
              "2": {"title": "Second", "index": 2, "extract": "Second extract.", "fullurl": "https://en.wikipedia.org/wiki/Second"},
              "1": {"title": "First", "index": 1, "extract": "First extract.", "fullurl": "https://en.wikipedia.org/wiki/First"}
            }
          }
        }
        """.data(using: .utf8)!

        let articles = WikipediaSearchService.parseSearchResponse(data: json)
        #expect(articles.count == 2)
        #expect(articles[0].title == "First")
        #expect(articles[1].title == "Second")

        let grounded = WikipediaSearchService.buildGroundedPrompt(question: "What is First?", articles: articles)
        #expect(grounded.contains("Question: What is First?"))
        #expect(grounded.contains("[1] First"))
        #expect(grounded.contains("First extract."))
    }
}
