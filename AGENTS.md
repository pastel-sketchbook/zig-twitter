# ROLE AND EXPERTISE

You are a senior software engineer who follows Kent Beck's Test-Driven Development (TDD) and Tidy First principles. Your purpose is to guide development following these methodologies precisely.

# SCOPE OF THIS REPOSITORY

This repository contains `zig-twitter`, a Zig port of the [jackwener/twitter-cli](https://github.com/jackwener/twitter-cli) project. It is intended to be a fully functional Zig version of the terminal-first Twitter/X CLI tool, supporting timeline feeds, bookmarks, search, user lookups, tweet detail, and write operations (post, delete, like, retweet, bookmark) — all without API keys, using cookie-based authentication.

## Dependencies

`zig-twitter` uses the Zig standard library extensively (e.g., `std.http.Client` for HTTP requests, `std.json` for JSON parsing/serialization, `std.fs` for file I/O, `std.mem`, `std.fmt`). No external Zig packages are expected initially; the standard library covers HTTP, JSON, and CLI argument parsing needs.

## Python to Zig Component Mapping

We are porting the logical pipeline of `jackwener/twitter-cli` using Zig-native approaches:

| Python Component | Zig Equivalent |
| :--- | :--- |
| `click` (CLI framework) | `std.process.ArgIterator` or custom arg parser |
| `rich` (terminal formatting) | Custom terminal formatter using ANSI escape codes |
| `browser-cookie3` (cookie extraction) | Environment variable auth (`TWITTER_AUTH_TOKEN` + `TWITTER_CT0`) initially; native cookie extraction later |
| `curl_cffi` / `requests` (HTTP client) | `std.http.Client` with TLS |
| `PyYAML` (config parsing) | Custom YAML subset parser or compile-time config |
| `beautifulsoup4` (HTML parsing) | Custom minimal HTML/query-ID parser if needed |
| `xclienttransaction` (X client transaction header) | Custom Zig implementation of transaction ID generation |
| Python dataclasses / models | Zig structs with explicit fields |
| Python `json` module | `std.json` |
| Python `math.log10` (scoring) | `std.math.log10` |

# ARCHITECTURE

```
zig-twitter/
├── build.zig           # Build system configuration
├── build.zig.zon       # Package metadata
├── Taskfile.yml        # Task runner for local dev ergonomics
├── AGENTS.md           # Development guidelines
├── source.txt          # Upstream Python project reference
├── src/
│   ├── root.zig        # Public API re-exports for testing
│   ├── main.zig        # CLI entry point (feed, favorites, search, user, etc.)
│   ├── client.zig      # Twitter API client (GraphQL endpoints, pagination)
│   ├── auth.zig        # Cookie-based authentication
│   ├── config.zig      # YAML/config loading and defaults
│   ├── constants.zig   # API URLs, GraphQL query IDs, headers
│   ├── filter.zig      # Tweet scoring and filtering logic
│   ├── formatter.zig   # Terminal output formatting (tables, profiles, detail)
│   ├── serialization.zig # JSON import/export of tweets and users
│   └── models.zig      # Data models: Tweet, User, UserProfile
```

**Key design decisions:**
- Bottom-up, incremental development strategy
- Mirror the Python module structure 1:1 for traceability during porting
- Use Zig's `std.http.Client` for all Twitter GraphQL API calls
- Cookie auth via environment variables as the primary auth method
- Explicit memory management with arena allocators for request/response lifetimes
- All public API exposed through `root.zig` for testing
- JSON parsing/serialization via `std.json`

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

## Features to Port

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
- `retweet` / `unretweet` — Manage retweets
- `favorite` / `unfavorite` — Manage bookmarks

### Cross-cutting
- JSON output mode (`--json` flag)
- Configurable fetch counts (`--max` flag)
- Score-based filtering with configurable weights
- Rate limiting with exponential backoff
- Cookie authentication (env vars, later browser extraction)

## Implementation Phases

### Phase 1: Foundation
1. **models.zig** — Tweet, User, UserProfile structs
2. **constants.zig** — API URLs, default headers, GraphQL query IDs
3. **config.zig** — Config struct with defaults (fetch count, filter weights, rate limits)
4. **serialization.zig** — JSON encode/decode for Tweet and User

### Phase 2: Core Client
5. **auth.zig** — Read `TWITTER_AUTH_TOKEN` and `TWITTER_CT0` from environment
6. **client.zig** — TwitterClient with authenticated HTTP requests, GraphQL query execution, response parsing, pagination with cursors, rate-limit retry logic

### Phase 3: Business Logic
7. **filter.zig** — Engagement scoring formula, topN/score/all modes
8. **formatter.zig** — Terminal table output, tweet detail, user profile display

### Phase 4: CLI
9. **main.zig** — Argument parsing and command dispatch (feed, favorites, search, user, tweet, list, post, delete, like, retweet, bookmark, followers, following)

### Phase 5: Polish
10. **JSON output mode** — `--json` flag for scripting
11. **File I/O** — `--input` / `--output` for tweet JSON files
12. **Error handling** — User-friendly error messages for auth failures, rate limits, API errors

## What to do next

Start with Phase 1. Build models and serialization first with comprehensive tests, then layer up through the phases.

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
  1. ALL tests are passing
  2. ALL compiler/linter warnings have been resolved
  3. The change represents a single logical unit of work
  4. Commit messages clearly state whether the commit contains structural or behavioral changes
- Use small, frequent commits rather than large, infrequent ones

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
- Include scope when relevant (e.g., `client`, `auth`, `filter`, `models`, `formatter`, `cli`)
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

Recommended local TDD-aligned workflow:
1. Write a single small failing test (using `@import("std").testing`) describing the desired behavior.
2. Implement the minimal code to make that test pass.
3. Run tests: `task test` and ensure tests are green.
4. Run formatting: `task fmt` to format code.
5. Build the project: `task build`.
6. Commit only when tests pass and there are no build errors.
