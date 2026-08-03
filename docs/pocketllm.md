# PocketLLM — the chat app

The repo's first act: a ChatGPT-style chat client backed only by the on-device
model. Airplane mode still answers. Pick a reasoning effort, set per-chat
system instructions; chats persist via SwiftData.

It can also expose **MCP (Model Context Protocol) servers as tools** to the
local model — each tool's JSON-Schema is bridged to a `GenerationSchema` and
handed to the session, and tool calls stream back as collapsible rows. MCP
calls are the only thing that ever touches the network.

## Running it

```bash
just flash   # iPhone (Release)
just sim     # iOS 27 simulator
just test    # PocketLLM unit tests in the simulator
```

## Details worth knowing

- Hand-authored `objectVersion 77` project with synchronized folders — new
  Swift files compile without project edits.
- `ChatEngine` owns one `LanguageModelSession` per chat, streams cumulative
  snapshots, and rebuilds transcripts on reopen.
- Reasoning effort maps to `ContextOptions.ReasoningLevel` per request.
- Dependency:
  [`modelcontextprotocol/swift-sdk`](https://github.com/modelcontextprotocol/swift-sdk)
  pinned at 0.12.1.
