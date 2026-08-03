# PocketLLM — the chat app

The repo's first act, and still a complete app in its own right: a
ChatGPT-style chat client backed only by the on-device model. Airplane mode
still answers. Chats persist via SwiftData, each with its own system
instructions and reasoning-effort setting, and the app can hand **MCP
(Model Context Protocol) tools** to the local model.

## Chat

- Every chat keeps its own **system instructions** (the model's persona and
  rules) and its own **reasoning effort** (Light / Moderate / Deep). New
  chats start from app-wide defaults; changing a default never rewrites
  existing chats. Chats auto-title from your first message.
- Responses stream in live, and *Stop* keeps the partial answer. If the app
  dies mid-stream, the next launch repairs the orphaned bubble: partial text
  is kept, and one that never received any text is marked "(interrupted)".
- Reopening a chat rebuilds the model's conversation context from the stored
  transcript, so a chat survives app relaunches with its memory intact.
- The app is candid about capability: if the device's model can't run (not
  eligible, Apple Intelligence off, model still downloading), a banner says
  exactly which, and Settings lists what the current model supports. On
  models without reasoning support, the effort picker plainly says it has no
  effect; when a response did involve an explicit reasoning pass, the bubble
  notes it.

## MCP tools

MCP servers are registered app-wide in Settings (URL plus an optional bearer
token, stored in the device Keychain — never in the chat database, with a
"Test connection" button that lists the server's tools), then enabled
per-chat. When a chat has servers enabled:

- Each tool's JSON-Schema is bridged to a Foundation Models
  `GenerationSchema`, so the model fills in arguments with constrained
  decoding. Unrepresentable corners of a schema degrade gracefully to
  free-form strings; only tools whose schemas can't be salvaged at all are
  dropped, with a banner saying so.
- Tool names are namespaced `<server>_<tool>` and de-duplicated across
  servers.
- Tool calls render as collapsible rows in the chat — arguments and result,
  or "Running…" while in flight. A failing tool returns its error *as the
  tool result*, so a flaky server makes the model apologize and carry on
  rather than killing the whole turn.
- **MCP calls are the only thing that ever touches the network.** The
  model's own replies are generated on-device, and the app's transport
  security allows plain HTTP only on the local network (for testing servers
  on your LAN); public servers must use HTTPS.

## Running it

```bash
just flash   # iPhone (Release)
just sim     # iOS 27 simulator
just test    # PocketLLM's 21 unit tests, in the simulator
```

## Details worth knowing

- Hand-authored `objectVersion 77` Xcode project with synchronized folders —
  new Swift files compile without touching the project file.
- `ChatEngine` owns one `LanguageModelSession` per open chat. The session is
  rebuilt only when its instructions or enabled-server set change (a rebuild
  re-lists MCP tools over the network); reasoning effort is applied per
  request, and only when the model reports it supports reasoning.
- Dependency:
  [`modelcontextprotocol/swift-sdk`](https://github.com/modelcontextprotocol/swift-sdk)
  pinned at 0.12.1 — the app's only package dependency.
