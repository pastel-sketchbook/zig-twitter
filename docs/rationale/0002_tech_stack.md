# ADR 0002: Technology Stack

## Status

Accepted

## Context

zig-twitter is a terminal-first Twitter/X client with two layers: a compiled CLI binary and an interactive TUI. Each layer has its own runtime, language, and toolchain. This document records the technology choices for each layer, why they were made, and what alternatives were considered.

The project originated as a Zig port of [jackwener/twitter-cli](https://github.com/jackwener/twitter-cli), a Python CLI built with Click, Rich, requests/curl_cffi, and browser-cookie3. The port aimed to produce a single static binary with no runtime dependencies, fast startup, and low memory usage, while adding an interactive TUI that the Python project lacked.

## Decision

### CLI layer: Zig 0.15, standard library only

The CLI is written in Zig (currently 0.15.x) using the standard library exclusively. There are zero external Zig packages.

| Responsibility | Zig module |
|---|---|
| HTTP client (TLS, GraphQL) | `std.http.Client` |
| JSON parsing and serialization | `std.json` |
| File I/O, config loading | `std.fs`, `std.mem`, `std.fmt` |
| Argument parsing | `std.process.ArgIterator` (manual parser) |
| Terminal formatting | Custom ANSI escape code formatter |
| Memory management | Arena and general-purpose allocators |
| Build system | `build.zig` (Zig's built-in build system) |
| Tests | `std.testing` (inline and file-based tests) |

### TUI layer: Bun + OpenTUI + SolidJS

The TUI is a TypeScript sub-project in `tui/` that runs on the Bun runtime.

| Responsibility | Package |
|---|---|
| Runtime / bundler | Bun (with `--hot` for dev) |
| Terminal rendering | `@opentui/solid` ^0.1.77 |
| Reactive state | `solid-js` ^1.9.11 |
| Linting and formatting | `@biomejs/biome` ^2.4.2 |
| JSX transform | `@opentui/solid/preload` (via `bunfig.toml`) |
| Type checking | TypeScript (strict mode, `noEmit`) |

### Developer tooling

| Tool | Purpose |
|---|---|
| Taskfile (v3) | Local dev task runner (`task build`, `task test`, `task run:tui`) |
| `zig fmt` | Zig code formatting |
| `bunx @biomejs/biome check` | TypeScript linting and formatting |
| `zig build test` | Unit test runner (60+ tests via `src/root.zig`) |

## Rationale

### Why Zig for the CLI

**Single static binary.** Zig compiles to a native binary with no runtime, no garbage collector, and no dynamic dependencies. The resulting `zig-twitter` binary starts in under 5ms and runs on any macOS/Linux machine without installing a runtime. The Python original required a Python interpreter, pip, virtualenv, and 8+ transitive dependencies.

**Standard library sufficiency.** Zig's standard library provides everything the CLI needs: an HTTP client with TLS (`std.http.Client`), a full JSON parser/serializer (`std.json`), filesystem access, memory allocation, and formatting. No package manager, no dependency resolution, no version conflicts. The build and test cycle is `zig build` and `zig build test` — nothing else.

**Explicit memory management.** Twitter API responses are transient — fetch, parse, format, discard. Zig's arena allocators are a natural fit: allocate everything for a request in one arena, free it all at once when done. There is no GC pause, no finalizer ordering, and no hidden allocation. This matters for a CLI that should feel instant.

**Compile-time safety.** Zig catches null pointer dereferences, integer overflow, out-of-bounds access, and use-after-free at compile time or with runtime safety checks in debug builds. The Python original silently swallowed `None` values and `KeyError` exceptions in deeply nested Twitter API JSON. Zig's explicit error unions (`!`) force every failure path to be handled.

**Porting fidelity.** The Python-to-Zig port mirrors the original module structure 1:1 (`client.py` -> `client.zig`, `models.py` -> `models.zig`, etc.) for traceability. Zig's struct-based data modeling maps cleanly to Python dataclasses, and `std.json` parsing maps to Python's `json` module. See the component mapping table in AGENTS.md.

#### Alternatives considered

**Rust.** Viable, but the project prioritized Zig's simpler mental model (no borrow checker, no lifetimes syntax, no macro system) and its C-interop story. Zig also compiles significantly faster than Rust for a project this size.

**Go.** Would work, but produces larger binaries (~10MB+ vs ~2MB for Zig), includes a GC runtime, and has weaker type-level guarantees for low-level data manipulation (JSON parsing into nested structs with optional fields).

**Staying in Python.** Defeated the purpose — the goal was a fast, dependency-free, single-binary tool.

### Why Bun for the TUI runtime

**Subprocess spawning.** The TUI's primary I/O operation is spawning the Zig CLI binary and reading its stdout. `Bun.spawn` is faster than Node's `child_process.spawn` and returns typed `ReadableStream` objects without callback gymnastics.

**Hot reload.** `bun --hot` provides instant hot reload during TUI development without a separate watch process or bundler configuration. Changes to any `.ts`/.tsx` file take effect in under 100ms.

**TypeScript-native.** Bun runs TypeScript directly — no `tsc` compilation step, no `ts-node`, no source maps to configure. The `tsconfig.json` is used for type checking only (`noEmit: true`).

**Speed.** Bun's startup time (~25ms) and JSON parsing speed matter for the TUI, which needs to feel responsive when the user presses a key and the TUI spawns a CLI subprocess, reads JSON, and re-renders.

#### Alternatives considered

**Node.js.** Would work, but requires a separate TypeScript compilation step (or `tsx`/`ts-node`), has slower subprocess spawning, and lacks built-in hot reload.

**Deno.** Viable, but the OpenTUI package ecosystem is npm-native. Deno's npm compatibility layer adds friction.

### Why OpenTUI + SolidJS for rendering

**Reactive terminal rendering.** OpenTUI provides a terminal renderer that accepts a component tree (like a DOM) and diffs it against the previous frame, emitting only the ANSI escape codes that changed. Combined with SolidJS signals, this means state changes automatically trigger minimal re-renders — no manual screen clearing, no full redraws, no cursor position bookkeeping.

**Component model.** The TUI has distinct UI regions (header, tweet list, tweet detail, user profile, status bar, input dialog) that compose naturally as components. OpenTUI's JSX support means these components look like standard UI code, not string concatenation of escape sequences.

**SolidJS over React.** SolidJS has no virtual DOM and no reconciliation overhead. Signal-based reactivity means a state change in `state.ts` directly updates only the DOM nodes (terminal cells) that depend on that signal. For a terminal UI where every unnecessary write is a visible flicker, this granularity matters.

**Theme support.** OpenTUI supports GPUI-compatible theme files (the same format as Zed editor themes). The TUI ships with 8 GPUI JSON themes plus 2 built-in themes, all hot-swappable with a single keypress.

#### Alternatives considered

**Ink (React for terminals).** Mature, but uses React's reconciliation model which is heavier than SolidJS for terminal rendering. Also tied to Node.js.

**Blessed / blessed-contrib.** Unmaintained. Last meaningful commit years ago.

**Raw ANSI in Zig (monolithic approach).** See ADR 0001 — this was rejected because building a reactive TUI framework in Zig would dwarf the actual application logic.

### Why Biome for linting/formatting

**Single tool.** Biome replaces both ESLint and Prettier with one binary. Configuration is a single `biome.json` file instead of `.eslintrc` + `.prettierrc` + plugin dependencies.

**Speed.** Biome is written in Rust and checks the entire TUI codebase in under 50ms. ESLint + Prettier on the same codebase takes 2-3 seconds.

**Zero plugins.** Biome's recommended ruleset covers everything needed for this project. No `eslint-plugin-solid`, no `eslint-config-prettier`, no peer dependency resolution.

### Why Taskfile for dev workflows

**Declarative, minimal.** `Taskfile.yml` is a single YAML file with no installation beyond the `task` binary. It replaces ad-hoc shell scripts and provides consistent commands across the two sub-projects (`task test` for Zig, `task run:tui` for the TUI).

**No build orchestration.** Taskfile is deliberately not a build system — Zig's `build.zig` handles compilation, and Bun handles TypeScript. Taskfile just provides short aliases for common developer actions: build, test, format, run, version bump, tag.

#### Alternatives considered

**Make.** Works, but Makefile syntax is error-prone (tabs vs spaces, implicit rules, shell escaping). Taskfile's YAML is simpler for a small set of developer convenience tasks.

**Just.** Similar to Taskfile but less widely adopted. Either would work.

**npm scripts / package.json scripts.** Only covers the TUI side. Would still need something for Zig commands.

### Why zero external Zig dependencies

The CLI uses no external Zig packages. Every feature — HTTP, JSON, formatting, arg parsing, config loading — is built on `std` or written from scratch.

**Stability.** Zig's package ecosystem is young and packages frequently break across compiler versions. By depending only on `std`, the project tracks exactly one moving target (the Zig compiler) instead of N.

**Auditability.** The entire dependency tree is the Zig standard library, which is well-tested, well-documented, and reviewed by the core team. No supply chain risk from third-party packages.

**Binary size.** No unused library code is linked. The binary contains only the standard library functions actually called, plus the application code.

**Porting traceability.** Each Python dependency maps to a specific Zig standard library module or a small custom implementation. This 1:1 mapping (documented in AGENTS.md) makes it easy to verify the port's correctness against the Python original.

## Consequences

### Positive

- Single `zig build` produces a self-contained binary with no runtime dependencies
- Two-language split matches the natural boundary: systems/network code in Zig, UI code in TypeScript
- Developer feedback loop is fast: `zig build test` for CLI (~2s), `bun --hot` for TUI (instant)
- Toolchain is minimal: Zig compiler, Bun runtime, Task runner, Biome linter — four tools total
- No package manager for the Zig side eliminates an entire class of dependency management problems

### Negative

- Zig 0.15 is pre-1.0; standard library APIs can change between releases (e.g., `std.Io.Writer.Allocating` is a recent addition)
- Two languages means contributors need familiarity with both Zig and TypeScript
- No shared type definitions between layers — the Tweet/User types are defined separately in `models.zig` and `fetcher.ts`
- Zig's compile errors and stack traces are less ergonomic than Rust's or Go's (no line numbers in release builds by default)

### Neutral

- The Zig standard library is comprehensive enough that no external packages have been needed so far, but this could change if features like WebSocket support or OAuth2 are added
- Bun is less mature than Node.js, but the TUI's usage surface is small (subprocess spawning, file I/O, JSON parsing)
- Biome's rule set is opinionated but the project accepts its defaults without customization
