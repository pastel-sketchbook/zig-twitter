# ADR 0001: CLI/TUI Hybrid Architecture

## Status

Accepted

## Context

zig-twitter is a terminal-first Twitter/X client. It needs two modes of interaction:

1. **Scriptable CLI** — Direct command-line usage for one-shot queries, piping to `jq`, shell scripts, cron jobs, and automation.
2. **Interactive TUI** — A persistent, keyboard-driven terminal interface for browsing timelines, reading tweets, navigating profiles, and performing write actions.

Both modes must talk to the same Twitter GraphQL API, authenticate the same way, and produce the same data. The question is how to structure the relationship between them.

### Options considered

**Option A: Monolithic Zig binary with built-in TUI.**
One binary, one language. The TUI would be implemented in Zig using raw ANSI escape codes or a Zig TUI library. The CLI and TUI share code at the function-call level.

**Option B: Hybrid — Zig CLI binary + TypeScript TUI as a subprocess consumer.**
The Zig binary is the single source of truth for all API interaction and data serialization. The TUI is a separate TypeScript/Bun process that spawns the CLI binary with `--json` flags and parses its stdout. The two communicate exclusively through a JSON contract over stdin/stdout.

**Option C: Shared library with FFI.**
Build the Zig code as a shared library (`.dylib`/`.so`) and call it from TypeScript via FFI (Bun's native FFI or N-API). The TUI calls Zig functions directly rather than spawning subprocesses.

## Decision

**Option B: Hybrid CLI/TUI with subprocess communication.**

## Rationale

### Why not monolithic Zig (Option A)?

Zig has no mature TUI framework comparable to what exists in the TypeScript/Node ecosystem. Building a reactive terminal UI from scratch in Zig — with layout, scrolling, focus management, themes, input handling, and hot reload — would be a multi-month side project that dwarfs the actual Twitter client logic. The entire point of this project is to interact with Twitter, not to build a TUI framework.

OpenTUI (`@opentui/solid`) provides a production-quality terminal renderer with SolidJS reactive primitives, GPUI-compatible theme support, keyboard/paste/resize hooks, alternate screen management, and a component model. Using it cuts months of TUI infrastructure work.

### Why not FFI (Option C)?

FFI couples the TUI to the Zig binary at the ABI level. This means:
- Memory management becomes a cross-language problem (Zig allocators vs. JS garbage collection)
- Debugging crashes requires understanding both runtimes simultaneously
- The Zig binary can't be tested or used independently of the TUI
- Build complexity increases (shared library targets, header generation, FFI bindings)
- Hot reload of the TUI during development becomes harder

Subprocess spawning avoids all of these. The Zig binary is a self-contained executable. The TUI is a self-contained Bun process. They communicate through a text protocol (JSON on stdout, exit codes for status).

### Why subprocess JSON is good enough

The data volumes are small. A typical timeline fetch returns 20-50 tweets, each a few KB of JSON. Parsing 50 tweets from a subprocess takes single-digit milliseconds in Bun. There is no performance-sensitive inner loop between the CLI and TUI — the bottleneck is always the Twitter API network round-trip (hundreds of milliseconds), not local JSON parsing.

The subprocess model also gives us cursor-based pagination for free: the CLI accepts `--cursor` and returns the next cursor in its JSON output. The TUI stores the cursor in reactive state and passes it back to the CLI on the next fetch. No shared memory, no stateful connection — just stateless request/response.

### Benefits of this architecture

1. **Independent testability.** The Zig CLI has 60+ unit tests that run with `zig build test` and exercise argument parsing, serialization, filtering, and formatting without any TUI dependency. The TUI can be tested against mock CLI output.

2. **Scriptability.** The CLI works standalone. Users can pipe `zig-twitter feed --json` to `jq`, write shell scripts, or use it in automation without the TUI.

3. **Development velocity.** The TUI uses `bun --hot` for instant hot reload during development. Changes to the TUI don't require recompiling the Zig binary. Changes to the Zig binary don't require restarting the TUI (just re-triggering a fetch).

4. **Clean separation of concerns.** The Zig code handles: authentication, HTTP, GraphQL, JSON parsing, data modeling, filtering, serialization. The TypeScript code handles: terminal rendering, reactive state, keyboard navigation, themes, layout. Neither needs to know about the other's internals.

5. **Debuggability.** When something goes wrong, you can test the CLI independently (`zig-twitter feed --json | jq .`), inspect its stderr for errors, or test the TUI against a known-good JSON file. The failure boundary is clear.

## How the hybrid works in practice

### Data flow

```
User presses key in TUI
  → keyboard-handler.ts dispatches to handler
  → feed-handlers.ts calls fetchFeed(type, max, cursor)
  → fetcher.ts spawns: zig-twitter feed --json --type for-you --max 50 --cursor "abc123"
  → Zig binary authenticates, calls Twitter GraphQL API
  → Zig binary writes JSON to stdout: { "tweets": [...], "cursor": "xyz789" }
  → fetcher.ts reads stdout, parses JSON, maps raw types to app types
  → handler stores tweets and cursor in SolidJS signals
  → OpenTUI re-renders the tweet list reactively
```

### The JSON contract

The CLI's `--json` output is the interface between the two layers. It has three shapes:

**Tweet endpoints** (`feed`, `favorites`, `search`, `user-posts`, `likes`, `tweet`, `list`):
```json
{
  "tweets": [
    {
      "id": "1234567890",
      "text": "Hello world",
      "createdAt": "2025-01-15T12:00:00.000Z",
      "isRetweet": false,
      "retweetedBy": null,
      "lang": "en",
      "score": 42.5,
      "author": {
        "id": "987654321",
        "name": "Alice",
        "screenName": "alice",
        "profileImageUrl": "https://...",
        "verified": true
      },
      "metrics": {
        "likes": 100,
        "retweets": 25,
        "replies": 10,
        "quotes": 5,
        "views": 5000,
        "bookmarks": 3
      },
      "media": [],
      "urls": [],
      "quotedTweet": {
        "id": "1111111111",
        "text": "Original tweet",
        "author": { "screenName": "bob", "name": "Bob" }
      }
    }
  ],
  "cursor": "DAABCgABGR..."
}
```

**User list endpoints** (`followers`, `following`):
```json
{
  "users": [
    {
      "id": "987654321",
      "name": "Alice",
      "screenName": "alice",
      "bio": "...",
      "location": "...",
      "url": "...",
      "followers": 1000,
      "following": 500,
      "tweets": 5000,
      "likes": 10000,
      "verified": true,
      "profileImageUrl": "https://...",
      "createdAt": "2020-01-01T00:00:00.000Z"
    }
  ],
  "cursor": "DAABCgABGR..."
}
```

**Single user endpoint** (`user`):
```json
{
  "id": "987654321",
  "name": "Alice",
  "screenName": "alice",
  "bio": "...",
  "followers": 1000,
  "following": 500,
  "tweets": 5000,
  "likes": 10000,
  "verified": true,
  "profileImageUrl": "https://...",
  "createdAt": "2020-01-01T00:00:00.000Z"
}
```

**Write commands** (`post`, `delete`, `like`, `unlike`, `rt`, `unrt`, `favorite`, `unfavorite`):
No stdout. Status/progress on stderr. Exit code 0 = success, 1 = error.

**Error convention:**
All errors go to stderr with `Error: ...` prefix and exit code 1. The TUI's `fetcher.ts` checks `exitCode !== 0` and extracts the error message from stderr.

Key conventions:
- All JSON keys are **camelCase**
- `quotedTweet` is **omitted** (not `null`) when absent — optional field semantics
- `retweetedBy` is explicitly `null` when not a retweet — nullable field semantics
- User profile uses short keys: `followers`, `following`, `tweets`, `likes`
- The `cursor` field is `null` when there are no more pages

### Cursor-based pagination

The CLI and TUI collaborate on incremental loading through a cursor protocol:

1. **Initial fetch**: TUI calls CLI without `--cursor`. CLI returns tweets + cursor string.
2. **Store cursor**: TUI saves the cursor in a SolidJS signal (`state.cursor`).
3. **Load more**: User presses `m`. TUI calls CLI with `--cursor <stored_value>`. CLI resumes pagination from that point.
4. **Append**: TUI appends new tweets to the existing list (not replace). Updates cursor with the new value.
5. **End of data**: CLI returns `"cursor": null`. TUI hides the "m more" hint.

This is fully stateless on the CLI side — each invocation is independent. The TUI maintains the state between invocations.

### The fetcher bridge

`tui/src/fetcher.ts` is the single module that knows how to spawn the CLI binary and interpret its output. Every TUI handler calls fetcher functions; no other code touches `Bun.spawn` or the binary path.

The fetcher:
- Resolves the binary path relative to its own location (`../../zig-out/bin/zig-twitter`)
- Constructs the argument array for each command
- Spawns the process with `stdout: 'pipe'` and `stderr: 'pipe'`
- Reads both streams to completion
- Checks exit code
- Parses JSON stdout into typed objects
- Maps raw CLI types (nested author/metrics objects) to flat app types (authorName, likes, etc.)
- Returns a `FetchResult<T>` with `success`, `data`, `error`, and `cursor` fields

### Terminal lifecycle

The TUI uses OpenTUI's `CliRenderer` which manages:
- Alternate screen buffer (so the TUI doesn't clobber the user's scrollback)
- Raw mode on stdin (character-by-character input instead of line-buffered)
- Signal handlers for SIGINT, SIGTERM, SIGWINCH
- Cursor visibility

On exit, `renderer.destroy()` must be called to reverse all of these. The keyboard handler receives a `quit` callback (bound to `renderer.destroy()`) and uses it for both `q` and `Ctrl+C`. Calling `process.exit()` directly would skip cleanup and leave the terminal in a broken state (invisible cursor, raw mode still enabled, alternate screen not exited, ANSI escape sequences leaking into the shell).

### State management

All reactive state lives in `tui/src/state.ts` using SolidJS `createSignal`. The state object includes:
- **View state**: current view (`feed`, `detail`, `user`), feed type, feed source
- **Data state**: tweet list, selected tweet, user profile, search query, cursor, user posts target
- **Selection state**: selected index, scroll positions
- **UI state**: loading flag, error message, status bar text, input dialog state
- **Theme state**: all loaded themes, current index, active theme object

Handlers (`feed-handlers.ts`, `user-handlers.ts`, `action-handlers.ts`) are factory functions that close over the state object. They perform async operations (CLI subprocess calls via fetcher) and update state signals, which triggers OpenTUI re-renders automatically through SolidJS reactivity.

### Theme system

The TUI supports 10 themes:
- 2 built-in (dark, light) defined in `theme.ts`
- 8 loaded from GPUI JSON files in `tui/themes/`

GPUI themes are the same format used by Zed editor. The theme loader (`theme-loader.ts`) reads each JSON file, extracts color values from the GPUI color schema, and maps them to the TUI's `Theme` interface (background, foreground, accent, border, badge palette).

Initial theme is resolved by:
1. Check `~/.zig-twitter/prefs.json` for a saved preference
2. If no preference, detect terminal background color (dark vs. light)
3. Fall back to the dark built-in theme

Theme cycling (`T` key) rotates through all themes and persists the choice to `~/.zig-twitter/prefs.json`.

## File-level ownership

| Concern | Files | Language |
|---------|-------|----------|
| Twitter API, auth, data | `src/*.zig` | Zig |
| CLI arg parsing, output | `src/main.zig` | Zig |
| JSON serialization | `src/serialization.zig` | Zig |
| Subprocess bridge | `tui/src/fetcher.ts` | TypeScript |
| Reactive state | `tui/src/state.ts` | TypeScript |
| Input handling | `tui/src/keyboard-handler.ts` | TypeScript |
| Async handlers | `tui/src/handlers/*.ts` | TypeScript |
| Terminal rendering | `tui/src/components/*.tsx` | TypeScript/JSX |
| Theme loading | `tui/src/theme-loader.ts` | TypeScript |
| Status formatting | `tui/src/status.ts` | TypeScript |

## Consequences

### Positive
- Zig core is independently testable and scriptable
- TUI development has fast iteration with `bun --hot`
- Clean failure boundaries — CLI and TUI fail independently
- No cross-language memory management concerns
- JSON contract is inspectable with standard tools (`jq`, `curl`, etc.)
- Cursor pagination is stateless on the CLI side

### Negative
- Each TUI action incurs subprocess spawn overhead (~10-30ms on macOS)
- Two build systems to maintain (Zig + Bun/npm)
- JSON contract changes require coordinated updates to both layers
- No shared type definitions between Zig and TypeScript (types are duplicated)

### Neutral
- Total data size per fetch is small enough that subprocess overhead is negligible vs. network latency
- The JSON contract serves as implicit documentation of the CLI's output format
- Type duplication is manageable because the data model is small (~3 types: Tweet, User, UserProfile)
