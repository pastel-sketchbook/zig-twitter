import { For } from 'solid-js'
import type { AppState } from '../state'
import { parseStatusMessage } from '../status-parser'

export type { BadgeCategory, BadgeColor, BadgePalette, Segment } from '../status-parser'
export { classifyShortcut, isShortcutChunk, parseStatusMessage } from '../status-parser'

interface StatusBarProps {
  state: AppState
}

export function StatusBar(props: StatusBarProps) {
  const { state } = props
  const theme = () => state.theme()
  const segments = () => parseStatusMessage(state.status(), theme().badges)

  return (
    <box width="100%" height={1} flexDirection="row" backgroundColor={theme().statusBg}>
      <For each={segments()}>
        {(segment) => (
          <box
            height={1}
            backgroundColor={segment.badge ? segment.badge.bg : theme().statusBg}
            paddingLeft={segment.badge ? 1 : 2}
            paddingRight={segment.badge ? 1 : 0}
            flexShrink={0}
          >
            <text fg={segment.badge ? segment.badge.fg : theme().statusFg}>{segment.text}</text>
          </box>
        )}
      </For>
    </box>
  )
}
