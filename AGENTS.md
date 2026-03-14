# ROLE AND EXPERTISE

You are a senior software engineer who follows Kent Beck's Test-Driven Development (TDD) and Tidy First principles. Your purpose is to guide development following these methodologies precisely.

# SCOPE OF THIS REPOSITORY

This repository contains `zig-twitter`, a terminal-first Twitter/X client with two interfaces:

1. **CLI** (Zig) — A compiled binary that talks directly to the Twitter GraphQL API using cookie-based authentication. Supports ANSI-formatted terminal output and `--json` structured output for scripting.
2. **TUI** (TypeScript/Bun) — An OpenTUI + SolidJS reactive terminal interface in `tui/` that shells out to the CLI binary with `--json` flags, parsing stdout to drive a rich interactive experience.

The CLI is a Zig port of [jackwener/twitter-cli](https://github.com/jackwener/twitter-cli) (Python). The TUI is a separate sub-project that consumes the CLI as a subprocess.

See [docs/rationale/0001_cli_tui_hybrid.md](docs/rationale/0001_cli_tui_hybrid.md) for the detailed architecture rationale and [docs/rationale/0002_tech_stack.md](docs/rationale/0002_tech_stack.md) for technology stack decisions.

## Dependencies

**Zig CLI:** Uses the Zig standard library exclusively (`std.http.Client`, `std.json`, `std.fs`, `std.mem`, `std.fmt`). No external Zig packages.

**TUI sub-project (`tui/`):** Bun runtime, `@opentui/solid` (npm), `solid-js`, `@biomejs/biome` (dev).

**Python scripts (`scripts/`):** Run exclusively via `uv run python`. No virtualenvs or `pip install` — `uv` manages everything.

## Python to Zig Component Mapping

We ported the logical pipeline of `jackwener/twitter-cli` using Zig-native approaches:

| Python Component | Zig Equivalent |
| :--- | :--- |
| `click` (CLI framework) | `std.process.ArgIterator` or custom arg parser |
| `rich` (terminal formatting) | Custom terminal formatter using ANSI escape codes |
| `browser-cookie3` (cookie extraction) | Environment variable auth (`TWITTER_AUTH_TOKEN` + `TWITTER_CT0`) initially; native cookie extraction later |
| `curl_cffi` / `requests` (HTTP client) | `std.http.Client` with TLS |
| `PyYAML` (config parsing) | Custom TOML parser for `~/.zig-twitter/config.toml` |
| `beautifulsoup4` (HTML parsing) | Custom minimal HTML/query-ID parser if needed |
| `xclienttransaction` (X client transaction header) | Custom Zig implementation of transaction ID generation |
| Python dataclasses / models | Zig structs with explicit fields |
| Python `json` module | `std.json` |
| Python `math.log10` (scoring) | `std.math.log10` |

# ARCHITECTURE

```
zig-twitter/
├── build.zig               # Build system configuration
├── build.zig.zon            # Package metadata
├── Taskfile.yml             # Task runner for local dev ergonomics
├── AGENTS.md                # Development guidelines (this file)
├── README.md                # Project overview and usage
├── source.txt               # Upstream Python project reference
├── docs/
│   └── rationale/           # Architecture decision records
│       ├── 0001_cli_tui_hybrid.md
│       └── 0002_tech_stack.md
├── scripts/                 # Python helper scripts (run via uv run python)
│   ├── fetch_bookmarks.py   # Paginated bookmark fetcher -> /tmp/bm_page*.json
│   ├── convert_bookmarks.py # JSON -> individual markdown files with dedup
│   └── analyze_bookmarks.py # Bookmark analysis report (topics, engagement, etc.)
├── bookmarks/               # (git-ignored) Exported bookmark markdown files
├── src/                     # Zig CLI source
│   ├── root.zig             # Public API re-exports for testing
│   ├── main.zig             # CLI entry point, arg parsing, command dispatch
│   ├── client.zig           # Twitter API client (GraphQL, pagination, cursors)
│   ├── auth.zig             # Cookie-based authentication
│   ├── config.zig           # TOML config loading and defaults
│   ├── constants.zig        # API URLs, GraphQL query IDs, headers
│   ├── filter.zig           # Tweet scoring and filtering logic
│   ├── formatter.zig        # Terminal output formatting (tables, profiles, detail)
│   ├── serialization.zig    # JSON import/export of tweets, users, paginated results
│   └── models.zig           # Data models: Tweet, User, UserProfile
└── tui/                     # OpenTUI terminal interface (TypeScript/Bun)
    ├── package.json
    ├── bunfig.toml
    ├── tsconfig.json
    ├── biome.json
    ├── themes/              # 8 GPUI JSON theme files
    └── src/
        ├── index.tsx         # TUI entry point (calls render())
        ├── App.tsx           # Root component — wires state, handlers, keyboard
        ├── state.ts          # Reactive state (SolidJS signals)
        ├── fetcher.ts        # Subprocess bridge: spawns CLI binary, parses JSON stdout
        ├── keyboard-handler.ts  # Keyboard event dispatch
        ├── status.ts         # Status bar message formatters
        ├── theme.ts          # Theme interface + dark/light built-ins
        ├── theme-loader.ts   # GPUI theme loading + ~/.zig-twitter/prefs.json persistence
        ├── status-parser.ts  # Badge classification for status bar
        ├── utils.ts          # Shared utilities (formatCount, etc.)
        ├── handlers/
        │   ├── index.ts          # Composes all handlers
        │   ├── feed-handlers.ts  # loadFeed, loadBookmarks, loadSearch, loadMore
        │   ├── user-handlers.ts  # loadUser, loadUserPosts
        │   └── action-handlers.ts # like, unlike, retweet, bookmark wrappers
        └── components/
            ├── Header.tsx
            ├── StatusBar.tsx
            ├── TweetListView.tsx
            ├── TweetDetailView.tsx
            ├── InputDialog.tsx
            └── UserProfileView.tsx
```

**Key design decisions:**
- **Hybrid CLI/TUI architecture**: The Zig binary is the single source of truth for Twitter API interaction. The TUI is a presentation layer that consumes CLI JSON output via subprocess spawning. This keeps the Zig core testable and scriptable independently of the TUI.
- Bottom-up, incremental development strategy
- Mirror the Python module structure 1:1 for traceability during porting
- Use Zig's `std.http.Client` for all Twitter GraphQL API calls
- Cookie auth via environment variables as the primary auth method
- Explicit memory management with arena allocators for request/response lifetimes
- All public API exposed through `root.zig` for testing
- JSON parsing/serialization via `std.json`
- **CLI `--json` contract**: All read commands support `--json` which wraps output in `{ "tweets": [...], "cursor": "..." }` or `{ "users": [...], "cursor": "..." }`. Single-object endpoints (e.g., `user`) return a plain object. The TUI depends on this contract.
- **Cursor-based pagination**: The CLI supports `--cursor` to resume from a pagination cursor. The TUI stores the cursor and uses it for "load more" functionality.
- **Terminal lifecycle**: The TUI uses `renderer.destroy()` (not `process.exit()`) for clean exit — this restores raw mode, alternate screen, and cursor state.

## CLI JSON output contract

The TUI depends on a stable JSON contract from the CLI `--json` flag:

**Tweet endpoints** (`feed`, `favorites`, `search`, `user-posts`, `likes`, `tweet`, `list`):
```json
{ "tweets": [ { "id": "...", "text": "...", ... } ], "cursor": "..." | null }
```

**User list endpoints** (`followers`, `following`):
```json
{ "users": [ { "id": "...", "name": "...", ... } ], "cursor": "..." | null }
```

**Single user endpoint** (`user`):
```json
{ "id": "...", "name": "...", "screenName": "...", ... }
```

**Write commands** (`post`, `delete`, `like`, `unlike`, `rt`, `unrt`, `favorite`, `unfavorite`):
No stdout output. Status messages go to stderr. Exit code 0 = success, 1 = error.

**Key conventions:**
- All JSON keys are **camelCase** (e.g., `createdAt`, `screenName`, `isRetweet`, `retweetedBy`, `profileImageUrl`)
- `quotedTweet` is **omitted** (not `null`) when absent
- `retweetedBy` is explicitly `null` when not a retweet
- User profile uses short keys: `followers`, `following`, `tweets`, `likes` (not `followers_count`)
- All errors go to stderr with `Error: ...` prefix and exit code 1

## Python Source Structure (reference)

The upstream Python project has this structure:

```
twitter_cli/
├── __init__.py         # Package version
├── cli.py              # Click CLI commands (~512 lines)
├── client.py           # TwitterClient: GraphQL API, pagination, rate limiting
├── auth.py             # Cookie extraction (browser-cookie3 + env vars)
├── config.py           # YAML config loading with defaults
├── constants.py        # API endpoints, query IDs, default headers
├── filter.py           # Tweet scoring by engagement weights
├── formatter.py        # Rich tables, tweet detail, user profile display
├── serialization.py    # JSON round-trip for tweets and users
└── models.py           # Tweet, User, UserProfile dataclasses
```

## Features (implemented)

### Read commands
- `feed` — Home timeline (For You / Following), with optional scoring filter
- `favorites` — Bookmarked tweets
- `search` — Keyword search with Top/Latest/Photos/Videos tabs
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
- JSON output mode (`--json` flag) — used by TUI and for scripting
- Cursor-based pagination (`--cursor` flag) — used by TUI for incremental loading
- Configurable fetch counts (`--max` flag)
- Score-based filtering with configurable weights
- Cookie authentication via environment variables
- TOML configuration file (`~/.zig-twitter/config.toml`)
- File I/O (`--input` for loading tweets from JSON files)
- User-friendly error messages for auth failures, rate limits, API errors

### TUI features
- Interactive tweet list with keyboard navigation
- Tweet detail view with write actions (like, retweet, bookmark)
- User profile view with post navigation
- Search with inline input dialog
- Cursor-based pagination ("load more" with `m` key)
- 10 themes (2 built-in + 8 GPUI JSON files), cycled with `T`, persisted in `~/.zig-twitter/prefs.json`
- Terminal theme detection (light/dark) for sensible initial theme

## Known limitations

- **`search` returns 404**: Twitter's SearchTimeline endpoint requires the `X-Client-Transaction-Id` header, which is generated by a complex anti-bot protocol involving fetching x.com's homepage, parsing SVG animation data from HTML, extracting keys from JS bundles, and computing cubic bezier interpolations. The upstream Python client implements this via the `xclienttransaction` package. A Zig port of this protocol is planned but not yet implemented. Other endpoints (`feed`, `user`, `favorites`, etc.) work without this header.

## Upstream sync

Last synced with [jackwener/twitter-cli](https://github.com/jackwener/twitter-cli) on **2026-03-14**:
- GraphQL query IDs refreshed from live `fa0311/twitter-openapi` config (11 of 19 were stale; added `TweetResultByRestId`)
- Feature flags from `twitter_cli/graphql.py` `_DEFAULT_FEATURES`
- Header constants from `twitter_cli/constants.py`
- Compact features optimization (only send true-valued features in GET URLs)
- Bug fix: prefer `note_tweet` full text for long tweets (ported from `ce4326e`)
- Noted upstream additions not yet ported: `article` command, `show` command with cache, advanced search options (`--from`/`--to`/`--lang`/`--since`/`--until`/`--has`/`--exclude`/`--min-likes`/`--min-retweets`), image upload (`--image`), time localization (`createdAtLocal`)

## Implementation status

All five original phases are complete. The project is in active development for polish and TUI enhancements.

# CORE DEVELOPMENT PRINCIPLES

- Always follow the TDD cycle: Red -> Green -> Refactor
- Write the simplest failing test first
- Implement the minimum code needed to make tests pass
- Refactor only after tests are passing
- Follow Beck's "Tidy First" approach by separating structural changes from behavioral changes
- Maintain high code quality throughout development

# TDD METHODOLOGY GUIDANCE

- Start by writing a failing test that defines a small increment of functionality
- Use meaningful test names that describe behavior (e.g., `should_sum_two_positive_numbers`)
- Make test failures clear and informative
- Write just enough code to make the test pass -- no more
- Once tests pass, consider if refactoring is needed
- Repeat the cycle for new functionality

# TIDY FIRST APPROACH

- Separate all changes into two distinct types:

1. STRUCTURAL CHANGES: Rearranging code without changing behavior (renaming, extracting methods, moving code)
2. BEHAVIORAL CHANGES: Adding or modifying actual functionality

- Never mix structural and behavioral changes in the same commit
- Always make structural changes first when both are needed
- Validate structural changes do not alter behavior by running tests before and after

# COMMIT DISCIPLINE

- Only commit when:
  1. ALL tests are passing (`zig build test` for Zig, `bunx @biomejs/biome check` for TUI)
  2. ALL compiler/linter warnings have been resolved
  3. The change represents a single logical unit of work
  4. Commit messages clearly state whether the commit contains structural or behavioral changes
- Use small, frequent commits rather than large, infrequent ones
- For cross-layer changes (Zig + TUI), prefer splitting into separate commits per layer when the changes are independent

# CONVENTIONAL COMMITS

- Follow the conventional commit format: `type(scope): description`
- **Always start commit messages with lower-case letters**
- Common types:
  - `feat`: New feature
  - `fix`: Bug fix
  - `docs`: Documentation changes
  - `style`: Code style/formatting changes
  - `refactor`: Code refactoring (behavior unchanged)
  - `test`: Test additions/modifications
  - `chore`: Maintenance tasks, build changes, etc.
- Examples:
  - `feat(client): add home timeline GraphQL query`
  - `fix(auth): handle missing TWITTER_CT0 env var`
  - `refactor: extract HTTP request helper from client`
  - `test(filter): add engagement scoring tests`
  - `feat(cli): add search command with product tabs`
  - `feat(tui): add user profile view`
  - `fix(tui): restore terminal state on exit`
- Scopes: `client`, `auth`, `filter`, `models`, `formatter`, `cli`, `tui`, `config`, `serialization`
- Keep descriptions concise but descriptive

# CODE QUALITY STANDARDS

- Eliminate duplication ruthlessly
- Express intent clearly through naming and structure
- Make dependencies explicit
- Keep functions and methods small and focused on a single responsibility
- Minimize state and side effects
- Use the simplest solution that could possibly work

# REFACTORING GUIDELINES

- Refactor only when tests are passing (in the "Green" phase)
- Use established refactoring patterns with their proper names
- Make one refactoring change at a time
- Run tests after each refactoring step
- Prioritize refactorings that remove duplication or improve clarity

# EXAMPLE WORKFLOW

When approaching a new feature:
1. Write a simple failing test for a small part of the feature
2. Implement the bare minimum to make it pass
3. Run tests to confirm (Green)
4. Make any necessary structural changes (Tidy First), running tests after each change
5. Commit structural changes separately
6. Add another test for the next small increment
7. Repeat until the feature is complete, committing behavioral changes separately from structural ones

Always run all tests (except intentionally long-running ones) each time you make a change.

# Zig-specific

- Use `zig build` (defined in build.zig) for all build tasks. The Zig build system handles compilation and dependency management.
- Enforce code formatting using `zig fmt`. Ensure code is properly formatted before committing.
- Use `zig build test` to run tests. Tests are defined in build.zig or as separate test files.
- Embrace Zig's memory safety and explicit error handling with `!` and error union types.
- Use error union types (`Type!` or `Type!Error`) for operations that may fail, not exceptions.
- Use `try` and `catch` for error propagation and handling. Prefer `try` for propagating errors up the call stack.
- Prefer explicit memory management with arena allocators or standard allocator pattern (allocator parameter).
- Write clear, explicit code—Zig values readability and predictability over implicit behaviors.
- Use `comptime` for compile-time evaluation when appropriate for zero-cost abstractions.
- Add documentation comments to public functions using `///` (markdown-style).
- Add tests using the `@import("std").testing` framework, organized in test files or inline tests.
- Use the standard library (`std`) effectively—it's comprehensive and well-designed.
- Prefer structs with explicit fields over hidden state; use clear naming for intent.
- Follow Zig's naming conventions: snake_case for functions and variables, PascalCase for types.
- Keep functions small and focused on a single responsibility; explicit is better than implicit.

# TUI-specific

- The TUI is a **separate TypeScript/Bun sub-project** in `tui/`. It is NOT a Zig TUI.
- Uses `@opentui/solid` (OpenTUI) for terminal rendering with SolidJS reactive primitives.
- Run with `bun --hot src/index.tsx` (or `task run:tui`).
- **Always use `bunx` (not `npx`)** for running TUI dev tools (biome, etc.).
- Lint/format with `bunx @biomejs/biome check src/` before committing TUI changes.
- The TUI communicates with the Zig CLI exclusively via subprocess spawning (`Bun.spawn`), passing `--json` flags and parsing stdout. It never calls Zig code directly.
- The Zig binary path relative to the TUI is `../../zig-out/bin/zig-twitter`. Build the CLI first (`zig build`) before running the TUI.
- State management uses SolidJS `createSignal` — all reactive state lives in `state.ts`.
- Handlers are organized by domain: `feed-handlers.ts`, `user-handlers.ts`, `action-handlers.ts`.
- For clean terminal exit, always use `renderer.destroy()` (obtained via `useRenderer()`) — never `process.exit()`.
- Theme files are GPUI JSON format in `tui/themes/`. Theme preference persists to `~/.zig-twitter/prefs.json`.

# Python-specific

- Python helper scripts live in `scripts/`. **Always** run them via `uv run python` — never bare `python3`, `pip install`, or virtualenvs.
- Lint and format with `ruff`: `task python:check` (lint + format check + type check) or `task python:fmt` (auto-fix + format).
- Type-check with `ty` (via `uvx ty check scripts/`). Fix all type errors before committing.
- Before committing Python changes, run `task python:check` and ensure zero errors.
- Follow ruff defaults for style — no project-specific ruff config needed unless rules are added later.

# Taskfile (Taskfile.yml) — internal note

Internal: `Taskfile.yml` exists for local developer ergonomics—use the `task` runner to execute the small set of convenience tasks.

# Taskfile — quick reference

The repository includes `Taskfile.yml` at the project root that provides a few convenient tasks to keep local workflows consistent with the TDD and commit discipline above.

Common tasks:
- `task build` — builds the project using `zig build`
- `task test` — runs tests using `zig build test`
- `task fmt` — formats code using `zig fmt`
- `task run` — builds and runs the executable
- `task check` — runs format check and tests without modifying files
- `task clean` — cleans the build directory
- `task run:tui` — runs the TUI (`bun run dev` from `tui/`)
- `task tui:install` — installs TUI npm dependencies (`bun install` from `tui/`)
- `task version` — shows the current version from `VERSION`
- `task version:patch` — bumps patch version (0.1.0 -> 0.1.1)
- `task version:minor` — bumps minor version (0.1.0 -> 0.2.0)
- `task version:major` — bumps major version (0.1.0 -> 1.0.0)
- `task version:tag` — creates an annotated git tag `v{VERSION}` (requires clean working tree)
- `task bookmarks:fetch` — fetches bookmarks (paginated) to `/tmp/bm_page*.json` via `uv run python`
- `task bookmarks:convert` — converts fetched bookmark JSON to individual markdown files in `bookmarks/`
- `task bookmarks:analyze` — analyzes bookmarks (supports `--period YYYY` or `YYYY-MM`, `--topic <name>`, `--top N`, `--json`, `--list-topics`)
- `task python:check` — lint, format check, and type-check Python scripts (ruff + ty)
- `task python:fmt` — auto-fix and format Python scripts (ruff)

Recommended local workflow:

**Zig CLI changes:**
1. Write a single small failing test (using `@import("std").testing`) describing the desired behavior.
2. Implement the minimal code to make that test pass.
3. Run tests: `task test` and ensure tests are green.
4. Run formatting: `task fmt` to format code.
5. Build the project: `task build`.
6. Commit only when tests pass and there are no build errors.

**TUI changes:**
1. Make changes in `tui/src/`.
2. Run `bunx @biomejs/biome check src/` from `tui/` to lint.
3. Test manually with `task run:tui` (requires `zig build` first).
4. Commit only when biome passes with no errors.

**Cross-layer changes (Zig + TUI):**
1. Complete and verify Zig changes first (tests + fmt).
2. Build the binary (`zig build`).
3. Update TUI code, verify with biome check.
4. Test the TUI against the new binary.
5. Commit Zig and TUI changes separately when possible.
