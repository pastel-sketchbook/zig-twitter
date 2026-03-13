import { resolve } from 'node:path'
import { useKeyboard, usePaste, useRenderer, useTerminalDimensions } from '@opentui/solid'
import { onMount } from 'solid-js'
import { Header } from './components/Header'
import { ImageViewer } from './components/ImageViewer'
import { InputDialog } from './components/InputDialog'
import { MediaOverlay } from './components/MediaOverlay'
import { StatusBar } from './components/StatusBar'
import { TweetDetailView } from './components/TweetDetailView'
import { TweetListView } from './components/TweetListView'
import { UserProfileView } from './components/UserProfileView'
import { VideoPlayer } from './components/VideoPlayer'
import { createHandlers } from './handlers'
import { createKeyboardHandler } from './keyboard-handler'
import { createAppState } from './state'
import { loadAllThemes, resolveInitialThemeIdx } from './theme-loader'

function loadVersion(): string {
  try {
    const versionPath = resolve(import.meta.dir, '../../VERSION')
    const text = require('node:fs').readFileSync(versionPath, 'utf-8').trim()
    return text ? `v${text}` : 'v0.1.0'
  } catch (_e: unknown) {
    return 'v0.1.0'
  }
}

const APP_VERSION = loadVersion()

const App = () => {
  const dimensions = useTerminalDimensions()
  const renderer = useRenderer()

  const state = createAppState()
  const handlers = createHandlers(state)
  const quit = () => renderer.destroy()
  const handleKey = createKeyboardHandler(state, handlers, quit)

  state.setDimensions(dimensions)

  useKeyboard(handleKey)

  // Handle paste events in input mode
  usePaste((event) => {
    if (state.inputMode() !== 'none' && event.text) {
      state.setInputValue((prev) => prev + event.text)
    }
  })

  onMount(async () => {
    // Load themes
    try {
      const themes = await loadAllThemes()
      const idx = await resolveInitialThemeIdx(themes)
      state.setAllThemes(themes)
      state.setCurrentThemeIdx(idx)
      const resolved = themes[idx]
      if (resolved) state.setTheme(resolved.theme)
    } catch (_e: unknown) {
      // Theme loading is non-critical; built-in default already set
    }

    // Load feed
    try {
      await handlers.loadFeed()
    } catch (_e: unknown) {
      state.setError('Failed to load feed')
      state.setStatus('Error — R refresh, q quit')
    }
  })

  return (
    <box
      flexDirection="column"
      width="100%"
      height="100%"
      backgroundColor={state.theme().responseBg}
    >
      <Header state={state} version={APP_VERSION} />

      <box height={1} width="100%" backgroundColor={state.theme().responseBg} />

      <box flexDirection="row" width="100%" flexGrow={1}>
        {/* Left pane — tweet list */}
        <box
          flexDirection="column"
          width={state.activePane() === 'left' ? '60%' : '40%'}
          height="100%"
          borderStyle={state.activePane() === 'left' ? 'rounded' : undefined}
          borderColor={state.activePane() === 'left' ? state.theme().actionColor : undefined}
        >
          <TweetListView state={state} />
        </box>

        {/* Separator */}
        <box width={1} height="100%" backgroundColor={state.theme().primaryBorder} />

        {/* Right pane — detail or profile */}
        <box
          flexDirection="column"
          width={state.activePane() === 'right' ? '60%' : '40%'}
          height="100%"
          borderStyle={state.activePane() === 'right' ? 'rounded' : undefined}
          borderColor={state.activePane() === 'right' ? state.theme().actionColor : undefined}
        >
          <TweetDetailView state={state} />
          <UserProfileView state={state} />
        </box>
      </box>

      <box height={1} width="100%" backgroundColor={state.theme().bg} />

      <StatusBar state={state} />

      <InputDialog state={state} />
      <MediaOverlay state={state} />
      <ImageViewer state={state} />
      <VideoPlayer state={state} />
    </box>
  )
}

export default App
