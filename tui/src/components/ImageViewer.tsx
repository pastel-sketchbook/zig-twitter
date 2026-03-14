import { createEffect, createMemo, createSignal, onCleanup, Show } from 'solid-js'
import {
  clearKittyImage,
  converterName,
  fetchImage,
  pngDimensions,
  supportsKittyGraphics,
  writeKittyImage,
} from '../kitty-image'
import type { AppState, MediaItem } from '../state'

const KITTY_SUPPORTED = supportsKittyGraphics()

interface ImageViewerProps {
  state: AppState
}

export function ImageViewer(props: ImageViewerProps) {
  const { state } = props
  const theme = () => state.theme()

  // Local state for kitty image display
  const [imageData, setImageData] = createSignal<Buffer | null>(null)
  const [imageLoading, setImageLoading] = createSignal(false)
  const [imageError, setImageError] = createSignal<string | null>(null)
  let fetchController: AbortController | null = null

  const imageItems = createMemo(() => state.mediaItems().filter((m) => m.kind === 'photo'))

  const currentIdx = () => state.mediaViewerIdx()
  const current = () => imageItems()[currentIdx()] as MediaItem | undefined
  const total = () => imageItems().length

  const isOpen = () => state.mediaOverlayOpen() && state.mediaViewerMode() === 'image'

  const overlayWidth = () => state.dimensions().width - 14
  const overlayHeight = () => state.dimensions().height - 10
  const fullHeight = () => state.dimensions().height
  const centeredTop = () => Math.max(0, Math.floor((fullHeight() - overlayHeight()) / 2))
  const centeredLeft = () =>
    Math.max(0, Math.floor((state.dimensions().width - overlayWidth()) / 2))

  const innerWidth = () => overlayWidth() - 4

  // Image display area dimensions (in cells)
  const imageRows = () => Math.max(3, overlayHeight() - 7)
  const imageCols = () => Math.max(10, innerWidth() - 2)

  // Extract filename from URL
  const filename = () => {
    const item = current()
    if (!item) return ''
    try {
      const parts = item.url.split('/')
      const last = parts[parts.length - 1] ?? ''
      return last.split('?')[0] ?? last
    } catch (_e: unknown) {
      return item.url
    }
  }

  // Extract dimensions from the label (e.g., "Image (1200×675) — url")
  const imageDims = () => {
    const item = current()
    if (!item) return null
    const match = item.label.match(/\((\d+)×(\d+)\)/)
    if (match) {
      return { width: Number(match[1]), height: Number(match[2]) }
    }
    return null
  }

  // Kitty protocol: fetch image and display
  if (KITTY_SUPPORTED) {
    // Fetch image into memory when current item changes
    createEffect(() => {
      const item = current()
      const open = isOpen()

      // Cancel any in-flight fetch
      if (fetchController) {
        fetchController.abort()
        fetchController = null
      }

      if (!open || !item) {
        if (!open) clearKittyImage()
        setImageData(null)
        setImageLoading(false)
        setImageError(null)
        return
      }

      setImageLoading(true)
      setImageError(null)
      setImageData(null)

      // Estimate pixel dimensions from cell count (typical cell ~8x16 px)
      // This resizes the image before PNG encoding, drastically reducing data volume
      const pxWidth = imageCols() * 8
      const pxHeight = imageRows() * 16

      const controller = new AbortController()
      fetchController = controller

      fetchImage(item.url, controller.signal, pxWidth, pxHeight).then((data) => {
        if (controller.signal.aborted) return
        if (data) {
          setImageData(data)
          setImageLoading(false)
        } else {
          setImageError('Failed to download image')
          setImageLoading(false)
        }
        fetchController = null
      })

      onCleanup(() => {
        controller.abort()
      })
    })

    // Display image via kitty protocol when data is ready.
    // Re-emit periodically because OpenTUI redraws overwrite the image.
    // Each emission is wrapped in synchronized output (DEC 2026) to prevent flicker.
    createEffect(() => {
      const data = imageData()
      const open = isOpen()

      if (!data || !open) {
        clearKittyImage()
        return
      }

      // Available cell area for the image
      const areaCols = imageCols()
      const areaRows = imageRows()

      // Determine aspect-ratio-correct placement within the cell area.
      // Each terminal cell is roughly 8px wide × 16px tall, so the cell
      // aspect ratio is 0.5 (width/height in pixels per cell).
      const CELL_ASPECT = 0.5 // cellPixelWidth / cellPixelHeight
      let fitCols = areaCols
      let fitRows = areaRows

      const dims = pngDimensions(data)
      if (dims) {
        // Image aspect ratio in pixel space
        const imgAspect = dims.width / dims.height
        // Convert area dimensions to a comparable pixel-space aspect
        const areaAspect = (areaCols * CELL_ASPECT) / areaRows

        if (imgAspect > areaAspect) {
          // Image is wider than area — constrain by columns
          fitCols = areaCols
          fitRows = Math.max(1, Math.round((areaCols * CELL_ASPECT) / imgAspect))
        } else {
          // Image is taller than area — constrain by rows
          fitRows = areaRows
          fitCols = Math.max(1, Math.round((areaRows * imgAspect) / CELL_ASPECT))
        }
      }

      // Center within the available area
      const offsetRows = Math.floor((areaRows - fitRows) / 2)
      const offsetCols = Math.floor((areaCols - fitCols) / 2)

      // Calculate ANSI position (1-based)
      // Overlay top (0-based) + border(1) + title(1) + separator(1) → +3 content start
      // Convert to ANSI 1-based: +1
      const row = centeredTop() + 4 + offsetRows
      const col = centeredLeft() + 3 + offsetCols

      const emit = () => {
        // writeKittyImage uses i=1,p=1 for atomic replacement —
        // no need to clear first (no visible gap)
        writeKittyImage(data, row, col, fitCols, fitRows)
      }

      // Initial draw after OpenTUI's render pass settles
      const initTimer = setTimeout(emit, 50)
      // Re-emit every 200ms to survive redraws
      const interval = setInterval(emit, 200)

      onCleanup(() => {
        clearTimeout(initTimer)
        clearInterval(interval)
        clearKittyImage()
      })
    })
  }

  // Build an ASCII art frame placeholder for the image (non-kitty fallback)
  const frameLines = () => {
    const w = Math.max(20, innerWidth() - 4)
    const h = Math.max(4, overlayHeight() - 10)
    const lines: string[] = []

    lines.push(`┌${'─'.repeat(w - 2)}┐`)

    const midLine = Math.floor(h / 2)
    for (let i = 0; i < h - 2; i++) {
      if (i === midLine - 1) {
        const icon = '  IMAGE  '
        const pad = Math.max(0, Math.floor((w - 2 - icon.length) / 2))
        lines.push(
          `│${' '.repeat(pad)}${icon}${' '.repeat(Math.max(0, w - 2 - pad - icon.length))}│`
        )
      } else if (i === midLine && imageDims()) {
        const dim = imageDims()
        const dimStr = `${dim?.width} x ${dim?.height} px`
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

    lines.push(`└${'─'.repeat(w - 2)}┘`)
    return lines
  }

  return (
    <Show when={isOpen() && current()}>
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
          <box height={1} flexDirection="row">
            <text fg={theme().headerFg}>Image Viewer</text>
            <text fg={theme().mutedFg}>
              {' '}
              {currentIdx() + 1}/{total()}
              {KITTY_SUPPORTED ? ` [kitty+${converterName()}]` : ''}
            </text>
          </box>

          {/* Separator */}
          <box height={1}>
            <text fg={theme().primaryBorder}>{'─'.repeat(innerWidth())}</text>
          </box>

          {/* Image area */}
          <Show
            when={KITTY_SUPPORTED}
            fallback={frameLines().map((line) => (
              <box height={1}>
                <text fg={theme().mutedFg}>{line}</text>
              </box>
            ))}
          >
            <Show
              when={!imageLoading()}
              fallback={
                <box height={imageRows()} justifyContent="center" alignItems="center">
                  <text fg={theme().mutedFg}>Loading image...</text>
                </box>
              }
            >
              <Show
                when={!imageError()}
                fallback={
                  <box height={imageRows()} justifyContent="center" alignItems="center">
                    <text fg={theme().actionColor}>{imageError()} -- Enter to open in browser</text>
                  </box>
                }
              >
                {/* Blank space — kitty protocol renders the image here */}
                <box height={imageRows()} />
              </Show>
            </Show>
          </Show>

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
