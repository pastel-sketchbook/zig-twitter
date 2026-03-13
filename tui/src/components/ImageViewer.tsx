import { createMemo, Show } from 'solid-js'
import type { AppState, MediaItem } from '../state'

interface ImageViewerProps {
  state: AppState
}

export function ImageViewer(props: ImageViewerProps) {
  const { state } = props
  const theme = () => state.theme()

  const imageItems = createMemo(() => state.mediaItems().filter((m) => m.kind === 'photo'))

  const currentIdx = () => state.mediaViewerIdx()
  const current = () => imageItems()[currentIdx()] as MediaItem | undefined
  const total = () => imageItems().length

  const overlayWidth = () => Math.min(80, state.dimensions().width - 4)
  const overlayHeight = () => Math.min(20, state.dimensions().height - 4)
  const fullHeight = () => state.dimensions().height
  const centeredTop = () => Math.max(0, Math.floor((fullHeight() - overlayHeight()) / 2))
  const centeredLeft = () =>
    Math.max(0, Math.floor((state.dimensions().width - overlayWidth()) / 2))

  const innerWidth = () => overlayWidth() - 4

  // Extract filename from URL
  const filename = () => {
    const item = current()
    if (!item) return ''
    try {
      const parts = item.url.split('/')
      const last = parts[parts.length - 1] ?? ''
      // Strip query params
      return last.split('?')[0] ?? last
    } catch (_e: unknown) {
      return item.url
    }
  }

  // Extract dimensions from the label (e.g., "Image (1200×675) — url")
  const dimensions = () => {
    const item = current()
    if (!item) return null
    const match = item.label.match(/\((\d+)×(\d+)\)/)
    if (match) {
      return { width: Number(match[1]), height: Number(match[2]) }
    }
    return null
  }

  // Build an ASCII art frame placeholder for the image
  const frameLines = () => {
    const w = Math.max(20, innerWidth() - 4)
    const h = Math.max(4, overlayHeight() - 10)
    const lines: string[] = []

    // Top border
    lines.push(`┌${'─'.repeat(w - 2)}┐`)

    // Content area with centered icon and info
    const midLine = Math.floor(h / 2)
    for (let i = 0; i < h - 2; i++) {
      if (i === midLine - 1) {
        const icon = '  📷  IMAGE  📷  '
        const pad = Math.max(0, Math.floor((w - 2 - icon.length) / 2))
        lines.push(
          `│${' '.repeat(pad)}${icon}${' '.repeat(Math.max(0, w - 2 - pad - icon.length))}│`
        )
      } else if (i === midLine && dimensions()) {
        const dim = dimensions()
        const dimStr = `${dim?.width} × ${dim?.height} px`
        const pad = Math.max(0, Math.floor((w - 2 - dimStr.length) / 2))
        lines.push(
          `│${' '.repeat(pad)}${dimStr}${' '.repeat(Math.max(0, w - 2 - pad - dimStr.length))}│`
        )
      } else if (i === midLine + 1) {
        const fname = filename().slice(0, w - 6)
        const pad = Math.max(0, Math.floor((w - 2 - fname.length) / 2))
        lines.push(
          `│${' '.repeat(pad)}${fname}${' '.repeat(Math.max(0, w - 2 - pad - fname.length))}│`
        )
      } else {
        lines.push(`│${' '.repeat(w - 2)}│`)
      }
    }

    // Bottom border
    lines.push(`└${'─'.repeat(w - 2)}┘`)
    return lines
  }

  return (
    <Show when={state.mediaOverlayOpen() && state.mediaViewerMode() === 'image' && current()}>
      <box position="absolute" top={0} left={0} width="100%" height={fullHeight()} zIndex={100}>
        <box
          position="absolute"
          top={centeredTop()}
          left={centeredLeft()}
          width={overlayWidth()}
          height={overlayHeight()}
          borderStyle="rounded"
          borderColor={theme().actionColor}
          backgroundColor={theme().responseBg}
          zIndex={101}
          flexDirection="column"
          paddingLeft={1}
          paddingRight={1}
        >
          {/* Title bar */}
          <box height={1}>
            <text fg={theme().headerFg}>
              <strong>Image Viewer</strong>
            </text>
            <text fg={theme().mutedFg}>
              {' '}
              — {currentIdx() + 1}/{total()}
            </text>
          </box>

          {/* Separator */}
          <box height={1}>
            <text fg={theme().primaryBorder}>{'─'.repeat(innerWidth())}</text>
          </box>

          {/* Image frame placeholder */}
          {frameLines().map((line) => (
            <box height={1}>
              <text fg={theme().mutedFg}>{line}</text>
            </box>
          ))}

          {/* URL */}
          <box height={1} marginTop={1}>
            <text fg={theme().actionColor}>{current()?.url.slice(0, innerWidth())}</text>
          </box>

          {/* Controls */}
          <box height={1} flexDirection="row">
            <box height={1} backgroundColor={theme().badges.navigation.bg} flexShrink={0}>
              <text fg={theme().badges.navigation.fg}> ←/→ prev/next </text>
            </box>
            <text fg={theme().responseBg}> </text>
            <box height={1} backgroundColor={theme().badges.action.bg} flexShrink={0}>
              <text fg={theme().badges.action.fg}> Enter open </text>
            </box>
            <text fg={theme().responseBg}> </text>
            <box height={1} backgroundColor={theme().badges.navigation.bg} flexShrink={0}>
              <text fg={theme().badges.navigation.fg}> Esc back </text>
            </box>
          </box>
        </box>
      </box>
    </Show>
  )
}
