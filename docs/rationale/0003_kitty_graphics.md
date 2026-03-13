# ADR 0003: Kitty Graphics Protocol for Inline Image Display

## Status

Accepted

## Context

zig-twitter's TUI displays tweets that often contain images. Without inline image support, the TUI shows an ASCII art placeholder frame with metadata (filename, dimensions) and lets the user press Enter to open the image in an external application. This works but breaks the browsing flow — the user leaves the terminal, views the image, then returns.

Terminal emulators have evolved to support inline image display. Three protocols exist: Sixel (legacy, widely supported but low quality), iTerm2 inline images (macOS-specific), and the kitty graphics protocol (modern, high quality, growing adoption). The kitty protocol is supported by Ghostty, Kitty, and WezTerm — all popular among the developer audience this tool targets.

The question is how to integrate inline images into an OpenTUI-based SolidJS application that already owns stdout for terminal rendering.

### Options considered

**Option A: No inline images.**
Keep the ASCII placeholder. Users open images externally. Simple, no terminal compatibility concerns. But the TUI experience suffers — image-heavy timelines feel incomplete.

**Option B: Sixel protocol.**
Widely supported (xterm, mlterm, foot, and some configurations of other terminals). However, Sixel has a 1024-color limit, no alpha channel, and requires palette management. The protocol is also synchronous and can cause visible rendering artifacts during redraws. Ghostty supports kitty graphics natively but does not support Sixel.

**Option C: Kitty graphics protocol via stdout.**
Use `process.stdout.write()` to emit kitty protocol escape sequences alongside OpenTUI's own terminal output. Simpler conceptually — everything goes through one output stream.

**Option D: Kitty graphics protocol via /dev/tty.**
Open `/dev/tty` as a separate file descriptor and write kitty protocol data directly to the terminal device, bypassing stdout entirely. OpenTUI continues to own stdout for TUI rendering. The two output streams are physically separated.

## Decision

**Option D: Kitty graphics protocol via /dev/tty.**

## Rationale

### Why kitty protocol over Sixel (Option B)?

The target audience (developers using Ghostty, Kitty, or WezTerm) already has kitty protocol support. Ghostty — the primary development terminal for this project — supports kitty graphics natively but does not support Sixel. The kitty protocol offers full 32-bit color, alpha transparency, chunked transmission for large images, image placement at specific cell coordinates, and atomic replacement via image/placement IDs.

### Why /dev/tty instead of stdout (Option D over C)?

This was discovered empirically. Option C was implemented first and produced no visible image despite the protocol data being correctly formed.

The root cause: **stdout interleaving**. OpenTUI redraws the terminal by writing escape sequences to `process.stdout` on every render cycle. The kitty protocol requires multi-chunk transmission — a typical tweet image produces 200+ chunks of base64 data within a single protocol message. When both OpenTUI's render output and the kitty protocol data share the same `process.stdout` stream, the OS can interleave their write syscalls. This corrupts the kitty protocol stream from the terminal's perspective, and the terminal silently drops the malformed image data.

Writing to `/dev/tty` completely eliminates this problem. The kitty protocol data flows through a separate file descriptor directly to the terminal device. OpenTUI's stdout writes and the kitty protocol writes never share a buffer, so interleaving is impossible. The terminal receives both streams independently and processes them correctly.

This is analogous to how many TUI applications write debug logs to stderr while the TUI owns stdout — except here we use `/dev/tty` for a second category of terminal-bound output (graphics) that must not mix with the primary terminal output (text rendering).

```
OpenTUI render loop ──→ process.stdout ──→ terminal (text cells)
Kitty image emitter ──→ /dev/tty (fd)  ──→ terminal (image placement)
```

### Key implementation details

**Image format conversion.** Twitter serves JPEG images. The kitty protocol's `f=100` flag requires PNG data — Ghostty silently rejects JPEG data sent with this flag (no error, no image). All images are converted to PNG using macOS `sips` before transmission. This was the other major discovery during implementation; the `/dev/tty` fix only works if the data is actually valid PNG.

**Image resizing.** The `sips` conversion step also resizes images to fit the display area (estimated from cell count * typical cell pixel dimensions). A 1200px tweet image at ~300KB JPEG becomes ~600KB as a raw PNG conversion, but resizing to terminal dimensions produces a much smaller PNG, reducing the number of protocol chunks and transmission time.

**Periodic re-emission.** OpenTUI's render cycle repaints all terminal cells, which overwrites the area where the kitty image is displayed. The image must be re-emitted periodically (every 200ms via `setInterval`) to remain visible. Each emission uses synchronized output wrapping (`DEC 2026h/l`) to prevent partial-render flicker, and atomic replacement via fixed `i=1,p=1` image/placement IDs eliminates the need to delete-then-redraw (which would cause a visible gap).

**Terminal detection.** Kitty protocol support is detected at module load time by checking `TERM_PROGRAM` and `TERM` environment variables for known-compatible values (ghostty, kitty, wezterm). Non-kitty terminals get the ASCII art fallback.

**Graceful degradation.** If `/dev/tty` cannot be opened (e.g., in a CI environment or piped context), the code falls back to `process.stdout.write()`. If `sips` is unavailable (non-macOS), PNG conversion fails and the image shows an error state with the option to open externally.

## Consequences

### Positive

1. **Inline images work** in Ghostty, Kitty, and WezTerm without leaving the terminal.
2. **No interference with OpenTUI** — the /dev/tty approach is invisible to the TUI framework.
3. **Graceful fallback** — non-kitty terminals get the ASCII placeholder; the feature is purely additive.
4. **No new dependencies** — `sips` is a macOS built-in; the kitty protocol is plain escape sequences.

### Negative

1. **macOS-only image conversion.** The `sips` tool is macOS-specific. Linux would need an alternative (ImageMagick, `ffmpeg`, or a native PNG encoder). This is acceptable since the project currently targets macOS development use.
2. **200ms re-emission overhead.** Re-sending the full image 5 times per second adds background I/O. For a ~100KB resized PNG this is ~500KB/s — negligible for a local terminal, but worth noting.
3. **Cell-pixel estimation is imprecise.** The 8x16 pixel-per-cell assumption is a reasonable default but varies by terminal font and configuration. The kitty protocol's `c`/`r` cell-span parameters handle the final scaling, so this only affects the pre-resize optimization (slightly over- or under-sized source image).

## Reference implementation

The kitty protocol implementation was modeled on the working `kitty_render_image()` function in [yp](https://github.com/user/yp) (a Rust terminal image viewer), which uses the same approach: always convert to PNG, chunked `t=d` direct data, fixed `i=1,p=1` for atomic replacement, `q=2` to suppress terminal responses, and synchronized output wrapping.
