# zig-twitter

> **Unmaintained.** This project is not actively maintained. No bug fixes, feature requests, or pull reviews will happen — I don't have the time. If upstream [jackwener/twitter-cli](https://github.com/jackwener/twitter-cli) changes break something (stale GraphQL query IDs, new headers, endpoint changes), you are expected to fix it yourself — the codebase is designed to be LLM-friendly so point your coding agent at it. **Please do not open issues or bug reports on this repo.**

A terminal-first Twitter/X client written in Zig, with an optional rich TUI powered by OpenTUI. No API keys required — uses cookie-based authentication.

## Features

### Read commands
- `feed` — Home timeline (For You / Following), with optional engagement scoring
- `favorites` — Bookmarked tweets
- `search` — Keyword search (Top / Latest / Photos / Videos)
- `tweet` — Single tweet detail with replies
- `list` — Twitter List timeline
- `user` — User profile lookup
- `user-posts` — User's tweets
- `likes` — User's liked tweets
- `followers` / `following` — User's social graph

### Write commands
- `post` — Create new tweets and replies
- `delete` — Remove own tweets
- `like` / `unlike` — Manage likes
- `rt` / `unrt` — Manage retweets
- `favorite` / `unfavorite` — Manage bookmarks

### Cross-cutting
- `--json` flag on all read commands for scripting / TUI consumption
- `--max` flag for configurable fetch counts
- `--cursor` flag for cursor-based pagination
- `--input` flag for loading tweets from JSON files
- Score-based filtering with configurable engagement weights
- TOML configuration file (`~/.zig-twitter/config.toml`)

## Architecture

The project has two interfaces that share the same backend:

```
┌──────────────────────────────────────────────────┐
│                   User                           │
│          ┌──────────┬──────────┐                 │
│          │  CLI     │  TUI     │                 │
│          │  (Zig)   │  (Bun)   │                 │
│          └────┬─────┴────┬─────┘                 │
│               │          │ shells out            │
│               │          │ with --json           │
│               ▼          ▼                       │
│       ┌─────────────────────────┐                │
│       │  zig-twitter binary     │                │
│       │  (zig-out/bin/zig-twitter)               │
│       └───────────┬─────────────┘                │
│                   │                              │
│                   ▼                              │
│       ┌─────────────────────────┐                │
│       │  Twitter GraphQL API    │                │
│       └─────────────────────────┘                │
└──────────────────────────────────────────────────┘
```

- **CLI** (`src/main.zig`): Direct terminal output with ANSI formatting, or `--json` structured output
- **TUI** (`tui/`): OpenTUI + SolidJS reactive interface that spawns the CLI binary as a subprocess and parses JSON stdout

See [docs/rationale/0001_cli_tui_hybrid.md](docs/rationale/0001_cli_tui_hybrid.md) for a detailed rationale of this architecture.

## Prerequisites

- **Zig** (0.14+) for the CLI binary
- **Bun** (1.x) for the TUI (optional)
- **Task** ([taskfile.dev](https://taskfile.dev)) for convenience commands (optional)

## Authentication

Set two environment variables from your browser cookies:

```sh
export TWITTER_AUTH_TOKEN="your_auth_token_cookie"
export TWITTER_CT0="your_ct0_cookie"
```

## Quick start

### CLI

```sh
# Build
zig build

# Run commands directly
zig-out/bin/zig-twitter feed
zig-out/bin/zig-twitter feed --type following --max 20
zig-out/bin/zig-twitter search "zig programming" --json
zig-out/bin/zig-twitter user jack
zig-out/bin/zig-twitter like 1234567890
```

### TUI

```sh
# Install TUI dependencies (first time)
task tui:install    # or: cd tui && bun install

# Run the TUI
task run:tui        # or: cd tui && bun run dev
```

TUI keybindings:

| Key | View | Action |
|-----|------|--------|
| `q` | Any | Quit |
| `Ctrl+C` | Any | Force quit |
| `↑`/`k`, `↓`/`j` | Feed | Navigate tweets |
| `Enter` | Feed | Open tweet detail |
| `Esc` | Detail/User/Search | Go back |
| `f` | Feed | Toggle For You / Following |
| `R` | Feed | Refresh |
| `B` | Feed | Load bookmarks |
| `s` | Feed | Search |
| `m` | Feed | Load more (when cursor available) |
| `T` | Any | Cycle theme |
| `l` / `L` | Detail | Like / Unlike |
| `r` / `R` | Detail | Retweet / Unretweet |
| `b` / `B` | Detail | Bookmark / Unbookmark |
| `u` | Detail | View author profile |
| `p` | User | View user's posts |

## Project structure

```
zig-twitter/
├── build.zig               # Zig build system
├── build.zig.zon            # Package metadata
├── Taskfile.yml             # Task runner commands
├── AGENTS.md                # AI agent development guidelines
├── src/
│   ├── main.zig             # CLI entry point, arg parsing, command dispatch
│   ├── client.zig           # Twitter GraphQL API client, pagination, cursors
│   ├── auth.zig             # Cookie-based authentication
│   ├── config.zig           # TOML config loading
│   ├── constants.zig        # API URLs, GraphQL query IDs, headers
│   ├── filter.zig           # Tweet engagement scoring
│   ├── formatter.zig        # ANSI terminal output formatting
│   ├── serialization.zig    # JSON encode/decode for tweets and users
│   ├── models.zig           # Data models: Tweet, User, UserProfile
│   └── root.zig             # Public API re-exports for testing
├── tui/
│   ├── package.json         # Bun/npm package config
│   ├── biome.json           # Biome linter/formatter config
│   ├── themes/              # 8 GPUI JSON theme files
│   └── src/
│       ├── index.tsx         # TUI entry point
│       ├── App.tsx           # Root component
│       ├── state.ts          # Reactive state (SolidJS signals)
│       ├── fetcher.ts        # Shells out to CLI binary, parses JSON
│       ├── keyboard-handler.ts
│       ├── status.ts         # Status bar message formatters
│       ├── theme.ts          # Theme interface + built-in themes
│       ├── theme-loader.ts   # GPUI theme loading, preference persistence
│       ├── status-parser.ts  # Badge classification
│       ├── utils.ts          # Shared utilities
│       ├── handlers/         # Feed, user, action handler modules
│       └── components/       # Header, StatusBar, TweetList, TweetDetail, etc.
└── docs/
    └── rationale/            # Architecture decision records
```

## Development

```sh
task test       # Run Zig tests
task fmt        # Format Zig code
task build      # Build the binary
task check      # Format check + tests (CI-style)
task run:tui    # Run the TUI in dev mode
```

For the TUI sub-project, use `bunx @biomejs/biome check` for linting:

```sh
cd tui && bunx @biomejs/biome check src/
```

## Configuration

Optional TOML config at `~/.zig-twitter/config.toml`:

```toml
[fetch]
max_count = 50

[filter]
mode = "all"       # "all", "topN", or "score"
min_score = 0.0
top_n = 20

[filter.weights]
likes = 1.0
retweets = 1.5
replies = 1.0
quotes = 1.2
views = 0.1
bookmarks = 2.0
```

Theme preference is stored in `~/.zig-twitter/prefs.json` (auto-managed by the TUI).

## Acknowledgements

This project is a Zig port of [jackwener/twitter-cli](https://github.com/jackwener/twitter-cli), a Python-based Twitter CLI built with Click, Rich, requests/curl_cffi, and browser-cookie3. The original project provided the foundational design: cookie-based authentication, GraphQL API interaction, tweet scoring/filtering, and the overall module structure (`client`, `auth`, `models`, `formatter`, `filter`, `serialization`, `constants`, `config`).

The Zig port mirrors the Python module layout 1:1 for traceability, replacing each Python dependency with a Zig standard library equivalent or a custom implementation. The interactive TUI layer (OpenTUI + SolidJS) and the `--json` subprocess architecture are additions that do not exist in the upstream Python project.

See [docs/rationale/0002_tech_stack.md](docs/rationale/0002_tech_stack.md) for the full technology stack rationale, including the Python-to-Zig component mapping.

## License

MIT
