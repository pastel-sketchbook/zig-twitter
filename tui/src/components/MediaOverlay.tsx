import { For, Show } from 'solid-js'
import type { AppState } from '../state'

interface MediaOverlayProps {
  state: AppState
}

export function MediaOverlay(props: MediaOverlayProps) {
  const { state } = props
  const theme = () => state.theme()
  const items = () => state.mediaItems()
  const selectedIdx = () => state.mediaSelectedIdx()

  const overlayWidth = () => Math.min(80, state.dimensions().width - 4)
  const overlayHeight = () => Math.min(items().length + 6, state.dimensions().height - 4)
  const fullHeight = () => state.dimensions().height
  const centeredTop = () => Math.max(0, Math.floor((fullHeight() - overlayHeight()) / 2))
  const centeredLeft = () =>
    Math.max(0, Math.floor((state.dimensions().width - overlayWidth()) / 2))

  return (
    <Show when={state.mediaOverlayOpen() && items().length > 0}>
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
          {/* Title */}
          <box height={1}>
            <text fg={theme().headerFg}>
              <strong>Media &amp; Links</strong>
            </text>
          </box>

          {/* Separator */}
          <box height={1}>
            <text fg={theme().primaryBorder}>{'─'.repeat(overlayWidth() - 4)}</text>
          </box>

          {/* Items */}
          <For each={items()}>
            {(item, idx) => {
              const isSelected = () => idx() === selectedIdx()
              const icon = () => {
                switch (item.kind) {
                  case 'photo':
                    return '📷'
                  case 'video':
                    return '🎬'
                  case 'gif':
                    return '🔄'
                  case 'youtube':
                    return '▶️'
                  case 'link':
                    return '🔗'
                }
              }
              return (
                <box
                  height={1}
                  width="100%"
                  backgroundColor={isSelected() ? theme().selectedBg : undefined}
                >
                  <text fg={isSelected() ? theme().selectedFg : theme().responseFg}>
                    {isSelected() ? '> ' : '  '}
                    {icon()} {item.label}
                  </text>
                </box>
              )
            }}
          </For>

          {/* Controls */}
          <box height={1} flexDirection="row" marginTop={1}>
            <box height={1} backgroundColor={theme().badges.navigation.bg} flexShrink={0}>
              <text fg={theme().badges.navigation.fg}> ↑/↓ select </text>
            </box>
            <text fg={theme().responseBg}> </text>
            <box height={1} backgroundColor={theme().badges.action.bg} flexShrink={0}>
              <text fg={theme().badges.action.fg}> Enter open </text>
            </box>
            <text fg={theme().responseBg}> </text>
            <box height={1} backgroundColor={theme().badges.navigation.bg} flexShrink={0}>
              <text fg={theme().badges.navigation.fg}> Esc close </text>
            </box>
          </box>
        </box>
      </box>
    </Show>
  )
}
