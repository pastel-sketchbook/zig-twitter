import { createEffect, createMemo, createSignal, For, onCleanup, Show } from 'solid-js'
import type { AppState, MediaItem } from '../state'

interface VideoPlayerProps {
  state: AppState
}

// 8 segments that light up in sequence, cycling through badge colors
const SEGMENT_COUNT = 8

export function VideoPlayer(props: VideoPlayerProps) {
  const { state } = props
  const theme = () => state.theme()

  const videoItems = createMemo(() =>
    state.mediaItems().filter((m) => m.kind === 'video' || m.kind === 'gif' || m.kind === 'youtube')
  )

  const currentIdx = () => state.mediaViewerIdx()
  const current = () => videoItems()[currentIdx()] as MediaItem | undefined
  const total = () => videoItems().length

  const overlayWidth = () => Math.min(80, state.dimensions().width - 4)
  const overlayHeight = () => Math.min(18, state.dimensions().height - 4)
  const fullHeight = () => state.dimensions().height
  const centeredTop = () => Math.max(0, Math.floor((fullHeight() - overlayHeight()) / 2))
  const centeredLeft = () =>
    Math.max(0, Math.floor((state.dimensions().width - overlayWidth()) / 2))

  const innerWidth = () => overlayWidth() - 4

  const isYouTube = () => current()?.kind === 'youtube'
  const isGif = () => current()?.kind === 'gif'

  // Progress bar animation
  const [animFrame, setAnimFrame] = createSignal(0)
  let animTimer: ReturnType<typeof setInterval> | null = null

  createEffect(() => {
    if (state.mediaPlayerLoading()) {
      setAnimFrame(0)
      animTimer = setInterval(() => {
        setAnimFrame((f) => f + 1)
      }, 150)
    } else {
      if (animTimer) {
        clearInterval(animTimer)
        animTimer = null
      }
    }
  })

  onCleanup(() => {
    if (animTimer) clearInterval(animTimer)
  })

  // Color cycle for segments: rotate through badge bg colors
  const segmentColors = () => {
    const b = theme().badges
    return [
      b.navigation.bg,
      b.action.bg,
      b.modify.bg,
      b.info.bg,
      b.filter.bg,
      b.danger.bg,
      b.quit.bg,
      b.action.bg,
    ]
  }

  // Which segment is currently "active" (lit)
  const activeSegment = () => animFrame() % SEGMENT_COUNT

  // Extract YouTube video ID
  const youtubeId = () => {
    const item = current()
    if (!item || item.kind !== 'youtube') return null
    const url = item.url
    const watchMatch = url.match(/[?&]v=([^&]+)/)
    if (watchMatch) return watchMatch[1]
    const shortMatch = url.match(/youtu\.be\/([^?&]+)/)
    if (shortMatch) return shortMatch[1]
    return null
  }

  // Extract dimensions from the label
  const dimensions = () => {
    const item = current()
    if (!item) return null
    const match = item.label.match(/\((\d+)×(\d+)\)/)
    if (match) {
      return { width: Number(match[1]), height: Number(match[2]) }
    }
    return null
  }

  // Build the player frame
  const frameLines = () => {
    const w = Math.max(20, innerWidth() - 4)
    const h = Math.max(4, overlayHeight() - 10)
    const lines: string[] = []

    lines.push(`┌${'─'.repeat(w - 2)}┐`)

    const midLine = Math.floor(h / 2)
    for (let i = 0; i < h - 2; i++) {
      if (i === midLine - 1) {
        const icon = isYouTube()
          ? '  ▶️  YOUTUBE  ▶️  '
          : isGif()
            ? '  🔄  GIF  🔄  '
            : '  🎬  VIDEO  🎬  '
        const pad = Math.max(0, Math.floor((w - 2 - icon.length) / 2))
        lines.push(
          `│${' '.repeat(pad)}${icon}${' '.repeat(Math.max(0, w - 2 - pad - icon.length))}│`
        )
      } else if (i === midLine && isYouTube() && youtubeId()) {
        const idStr = `ID: ${youtubeId()}`
        const pad = Math.max(0, Math.floor((w - 2 - idStr.length) / 2))
        lines.push(
          `│${' '.repeat(pad)}${idStr}${' '.repeat(Math.max(0, w - 2 - pad - idStr.length))}│`
        )
      } else if (i === midLine && !isYouTube() && dimensions()) {
        const dim = dimensions()
        const dimStr = `${dim?.width} × ${dim?.height} px`
        const pad = Math.max(0, Math.floor((w - 2 - dimStr.length) / 2))
        lines.push(
          `│${' '.repeat(pad)}${dimStr}${' '.repeat(Math.max(0, w - 2 - pad - dimStr.length))}│`
        )
      } else {
        lines.push(`│${' '.repeat(w - 2)}│`)
      }
    }

    lines.push(`└${'─'.repeat(w - 2)}┘`)
    return lines
  }

  // Build array of segment indices for the progress bar
  const segments = () => Array.from({ length: SEGMENT_COUNT }, (_, i) => i)

  return (
    <Show when={state.mediaOverlayOpen() && state.mediaViewerMode() === 'video' && current()}>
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
              <strong>
                {isYouTube() ? 'YouTube Player' : isGif() ? 'GIF Player' : 'Video Player'}
              </strong>
            </text>
            <Show when={total() > 1}>
              <text fg={theme().mutedFg}>
                {' '}
                — {currentIdx() + 1}/{total()}
              </text>
            </Show>
          </box>

          {/* Separator */}
          <box height={1}>
            <text fg={theme().primaryBorder}>{'─'.repeat(innerWidth())}</text>
          </box>

          {/* Player frame */}
          {frameLines().map((line) => (
            <box height={1}>
              <text fg={theme().mutedFg}>{line}</text>
            </box>
          ))}

          {/* Progress bar — shown when launching */}
          <Show
            when={state.mediaPlayerLoading()}
            fallback={
              <box height={1} marginTop={1}>
                <text fg={theme().actionColor}>{current()?.url.slice(0, innerWidth())}</text>
              </box>
            }
          >
            <box height={1} flexDirection="row" marginTop={1}>
              <text fg={theme().mutedFg}>Launching </text>
              <For each={segments()}>
                {(i) => {
                  const active = () => activeSegment() === i
                  const trail = () => {
                    const dist = (activeSegment() - i + SEGMENT_COUNT) % SEGMENT_COUNT
                    return dist <= 2
                  }
                  const colors = segmentColors()
                  const bg = () => (active() ? colors[i] : trail() ? colors[i] : undefined)
                  const fg = () => (trail() ? colors[i] : theme().mutedFg)
                  return (
                    <box height={1} backgroundColor={bg()} flexShrink={0}>
                      <text fg={active() ? theme().responseBg : fg()}>..</text>
                    </box>
                  )
                }}
              </For>
              <text fg={theme().mutedFg}> </text>
            </box>
          </Show>

          {/* Controls */}
          <box height={1} flexDirection="row">
            <Show when={total() > 1}>
              <box height={1} backgroundColor={theme().badges.navigation.bg} flexShrink={0}>
                <text fg={theme().badges.navigation.fg}> ←/→ prev/next </text>
              </box>
              <text fg={theme().responseBg}> </text>
            </Show>
            <box height={1} backgroundColor={theme().badges.action.bg} flexShrink={0}>
              <text fg={theme().badges.action.fg}> p mpv </text>
            </box>
            <text fg={theme().responseBg}> </text>
            <box height={1} backgroundColor={theme().badges.action.bg} flexShrink={0}>
              <text fg={theme().badges.action.fg}> Enter browser </text>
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
