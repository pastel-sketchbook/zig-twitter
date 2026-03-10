import { Show } from 'solid-js'
import type { AppState } from '../state'

interface InputDialogProps {
  state: AppState
}

export function InputDialog(props: InputDialogProps) {
  const { state } = props
  const theme = () => state.theme()

  const dialogWidth = () => Math.min(60, state.dimensions().width - 4)
  const dialogHeight = 5
  const fullHeight = () => state.dimensions().height
  const centeredTop = () => Math.max(0, Math.floor((fullHeight() - dialogHeight) / 2))
  const centeredLeft = () => Math.max(0, Math.floor((state.dimensions().width - dialogWidth()) / 2))

  return (
    <Show when={state.inputMode() !== 'none'}>
      {/* Full-screen overlay */}
      <box position="absolute" top={0} left={0} width="100%" height={fullHeight()} zIndex={100}>
        {/* Dialog box */}
        <box
          position="absolute"
          top={centeredTop()}
          left={centeredLeft()}
          width={dialogWidth()}
          height={dialogHeight}
          borderStyle="rounded"
          borderColor={theme().primaryBorder}
          backgroundColor={theme().responseBg}
          zIndex={101}
          flexDirection="column"
          paddingLeft={1}
          paddingRight={1}
        >
          {/* Prompt */}
          <box height={1}>
            <text fg={theme().headerFg}>
              <strong>{state.inputPrompt()}</strong>
            </text>
          </box>

          {/* Input field */}
          <box height={1} width="100%">
            <text fg={theme().responseFg}>
              {'> '}
              {state.inputValue()}
              <strong>_</strong>
            </text>
          </box>

          {/* Hint */}
          <box height={1}>
            <text fg={theme().mutedFg}>Enter confirm / Esc cancel</text>
          </box>
        </box>
      </box>
    </Show>
  )
}
