# PocketLLM

A small iOS app: a ChatGPT/Claude-style chat client backed **only** by Apple's
on-device Foundation Model (`SystemLanguageModel`). No remote API, no Apple
Private Cloud Compute — put the phone in airplane mode and the model still
answers. You can pick a reasoning effort, set per-chat system instructions, and
your chats are saved on disk.

It can also expose **MCP (Model Context Protocol) servers** as tools to the
local model: register a server URL once at the app level, toggle it per chat,
and the model can call that server's tools mid-conversation through the
Foundation Models `Tool` protocol.

> The chat model runs entirely on-device. MCP tool calls are the only thing that
> touches the network — the tools live on a remote server, so calling them needs
> connectivity. Everything else works offline.

## Requirements

- **Xcode-beta 27.0** (Swift 6.4, iOS 27 SDK). The reasoning-effort API
  (`ContextOptions`) only exists in the iOS 27 SDK, so builds **must** use the
  beta toolchain:
  ```bash
  export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
  ```
  A stock Xcode 26 has no iOS 27 SDK and the reasoning API silently compiles out.
- An **Apple-Intelligence-capable device** (A17 Pro / M-series, Apple
  Intelligence enabled) for real generation. In the Simulator the model may
  report unavailable — the app degrades gracefully with a banner, and everything
  except live token generation is still exercisable.

## Build & run

With [`just`](https://github.com/casey/just) (recipes default the toolchain to
the Xcode 27 beta):

```bash
just flash   # build + install + launch on a connected iPhone (Release)
just sim     # build + install + launch in the iOS 27 simulator (Debug)
just test    # run the unit tests in the iOS 27 simulator
```

`just flash` needs Developer Mode + a trusted USB connection, and real on-device
generation needs Apple Intelligence (A17 Pro / M-series); set
`POCKETLLM_DEVICE=<udid>` if device auto-detection misfires. The raw commands
behind these recipes:

```bash
export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer

# First build resolves SwiftPM packages (needs network once; the app's model
# calls stay offline at runtime).
xcodebuild -resolvePackageDependencies -project app/PocketLLM.xcodeproj -scheme PocketLLM

xcrun simctl boot "iPhone 17 Pro"     # iOS 27.0 runtime; ignore "already booted"

xcodebuild build -project app/PocketLLM.xcodeproj -scheme PocketLLM \
  -sdk iphonesimulator27.0 -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' \
  -derivedDataPath build

xcrun simctl install booted build/Build/Products/Debug-iphonesimulator/PocketLLM.app
xcrun simctl launch booted dev.mbw.PocketLLM
```

Run the unit tests:

```bash
xcodebuild test -project app/PocketLLM.xcodeproj -scheme PocketLLM \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0'
```

## How it works

- **SwiftUI + SwiftData + `@Observable`.** Chats, messages, and MCP server
  configs are SwiftData `@Model`s persisted on disk; app-wide defaults live in
  `UserDefaults`; MCP bearer tokens live in the Keychain.
- **The Xcode project uses synchronized folders** (`objectVersion 77`) — any
  `.swift` file under `app/PocketLLM/` is compiled automatically; no per-file
  project edits.
- **Streaming generation.** `ChatEngine` owns one `LanguageModelSession` per open
  chat and streams cumulative snapshots into the assistant bubble, coalescing
  SwiftData writes. Reasoning effort maps to `ContextOptions.ReasoningLevel`
  (`.light/.moderate/.deep`) per request; system instructions and the tool set
  are baked into the session and rebuilt only when they change. Reopening a chat
  rebuilds the session's `Transcript` from stored messages, so context survives
  relaunch.
- **MCP → Foundation Models bridge.** When a chat's enabled servers advertise
  tools, each tool's JSON-Schema `inputSchema` is converted to a
  `GenerationSchema` (`SchemaBridge`) and wrapped as a Foundation Models `Tool`
  (`MCPBridgeTool`, `Arguments = GeneratedContent`). Passing those tools to the
  session lets the model call them; a single `streamResponse` runs the whole
  loop and each call is surfaced as a collapsible "tool" row by walking the
  response's transcript entries. Tool arguments cross to the MCP client as
  Sendable `MCP.Value`s.

### Layout

```
app/
  PocketLLM.xcodeproj/        # hand-authored project + SwiftPM ref to the MCP SDK
  Info.plist
  PocketLLM/
    App/                      # @main, root navigation
    Core/                     # AppSettings, ChatStore, KeychainStore
    Models/                   # ChatSession, ChatMessage, MCPServerConfig, enums
    Features/Chat/            # ChatView, ChatViewModel, ChatEngine, MessageBubble
    Features/Sessions/        # session list + per-chat config
    Features/Settings/        # app settings + MCP server editor
    Features/LLM/             # model availability
    MCP/                      # MCPClient, SchemaBridge, MCPBridgeTool
  PocketLLMTests/             # model-free unit tests
```

## Dependencies

- [`modelcontextprotocol/swift-sdk`](https://github.com/modelcontextprotocol/swift-sdk)
  (product `MCP`), pinned to `0.12.1`, via SwiftPM — the MCP client transport.
  It's linked into the app only; the unit-test bundle reaches MCP-backed code
  through the host app to avoid duplicate static linking.
- Apple `FoundationModels` and `SwiftData` (system frameworks).

## ReasoningKit — how much reasoning can you squeeze out of Apple's model?

`ReasoningKit/` is a local Swift package adapting the inference-time half of
Sebastian Raschka's *Build a Reasoning Model (From Scratch)* to Apple's built-in
on-device model. The book improves a model three ways — better prompting and
sampling at inference time, RL training, and distillation. Only the first is
possible against a model you cannot open, so that is the whole project: a
verified math evaluator, then chain-of-thought, self-consistency, best-of-N, and
self-refinement stacked on top of it, each measured against a recorded baseline.

The interesting part is the boundary. Foundation Models gives you prompts,
sampling knobs, seeds, and text; it never gives you logits, per-token
logprobs, token IDs, or weights. Those absences are named in the type system and
pinned by tests, so a technique that needs them fails loudly instead of quietly
becoming something weaker.

Design of record: [REASONING_MODEL_TDD_PLAN.md](REASONING_MODEL_TDD_PLAN.md)
(which also retains the deferred open-weights track). Scope rationale and
deliberate book-divergences: [DIVERGENCES.md](DIVERGENCES.md).

The package is implemented and green: five Swift Testing suites (built
test-first from the plan, now passing), with the grader pinned to **101/101
agreement** with the book's own Python `grade_answer` on a recorded corpus,
and the device tests running against the real model on Apple Intelligence
hardware.

```bash
just kit-test        # UnitOnly plan — pure Swift, runs anywhere
just kit-test-full   # DeviceFull — adds .device tests (skip cleanly without Apple Intelligence)
just kit-test-heavy  # + .heavy dev25 evals and sweeps
```

`tools/record_fixtures.py` records the one book-parity golden that needs no
model (the verifier corpus, graded by the book's actual code) and bundles the
MATH-500 / dev25 datasets.

## ReasoningLab — the demo app

`ReasoningLab/` is the end-user face of all of it: a self-contained iOS 27 app
(iPhone 17 class) that runs Apple's on-device model **out of the box** against
an **enhanced** pipeline — chain-of-thought, self-consistency voting,
best-of-N, self-refinement, all configurable in a menu whose every control
names its book section — over Dev 25 or the full MATH-500, live score race and
telemetry included (battery, thermal, chars/sec). Every problem drills down to
the question, expected answer, and both responses, typeset offline with
bundled KaTeX.

```bash
just lab-sim     # build + launch in the iOS 27 simulator
just lab-flash   # build + install on a connected iPhone
```
