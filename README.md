# qq

A native Apple Silicon macOS 26 (Tahoe) menu bar app for fast, **one-shot** quick questions to any local or custom AI endpoint — styled with native macOS **Liquid Glass** (`NSGlassEffectView`).

### Prompt (`⌥Space`)

![qq prompt bar](docs/screenshots/prompt.png)

### One-Shot Formatted Response

![qq formatted response](docs/screenshots/response.png)

## Highlights
- **Lives in the menu bar** (`LSUIElement` — no Dock icon) with a custom geometric Retina **`qq`** monogram glyph.
- **Spotlight-style floating Liquid Glass panel** (`NSGlassEffectView`, Standard or Ultra-Clear glass).
- **Short global shortcut** (`⌥Space` by default, customizable in Settings; works without Accessibility permissions).
- **Strictly one-shot**: every question clears the previous answer and sends only your single prompt (no chat history), rendered with full Markdown support (headings, nested lists, tables, blockquotes, syntax cards, inline code).
- **Auto-Detecting Local & Custom Endpoints**:
  - Paste any local URL (Ollama, LM Studio, `llama-server`, MLX LM server, vLLM, Jan) or click **Scan Local** to detect server type, protocol, and served/loaded models automatically.
  - Supports **OpenAI-Compatible**, **Ollama Native**, **Anthropic Messages**, and **Custom HTTP / JSON** endpoints.
- **Optional One-Shot Wikipedia Grounding**: toggleable checkbox in Settings and the menu bar to pull concise Wikipedia reference context for your local model to summarize.

## Build & Package
```bash
# Build qq.app
./scripts/build-app.sh
open dist/qq.app

# Build compressed drag-to-Applications DMG
./scripts/build-dmg.sh 1.0.0
```

Configuration is stored as human-readable JSON at:
`~/Library/Application Support/qq/settings.json`
