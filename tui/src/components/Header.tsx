import type { AppState } from '../state'

interface HeaderProps {
  state: AppState
  version: string
}

export function Header(props: HeaderProps) {
  const { state, version } = props
  const theme = () => state.theme()

  const headerText = () => {
    const feedLabel = state.feedType() === 'for_you' ? 'For You' : 'Following'
    const dims = `${state.dimensions().width}x${state.dimensions().height}`

    if (state.view() === 'feed') {
      const source = state.feedSource()
      if (source === 'bookmarks') {
        return `${version} zig-twitter — Bookmarks — ${dims}`
      }
      if (source === 'search') {
        const query = state.searchQuery()
        return `${version} zig-twitter — Search: "${query}" — ${dims}`
      }
      return `${version} zig-twitter — ${feedLabel} — ${dims}`
    }
    if (state.view() === 'search') {
      const query = state.searchQuery()
      return `${version} zig-twitter — Search: ${query || '...'}`
    }
    if (state.view() === 'user') {
      const user = state.userProfile()
      return `${version} zig-twitter — @${user?.screenName || '...'}`
    }
    if (state.view() === 'detail') {
      const tweet = state.selectedTweet()
      return `${version} zig-twitter — Tweet by @${tweet?.authorHandle || '...'}`
    }
    return `${version} zig-twitter`
  }

  const themeName = () => {
    const themes = state.allThemes()
    const idx = state.currentThemeIdx()
    return themes[idx]?.name ?? ''
  }

  return (
    <box
      width="100%"
      height={1}
      paddingLeft={2}
      paddingRight={2}
      flexDirection="row"
      justifyContent="space-between"
      alignItems="center"
      backgroundColor={theme().headerBg}
    >
      <text fg={theme().headerFg}>
        <strong>{headerText()}</strong>
      </text>
      <text fg={theme().mutedFg}>[{themeName()}]</text>
    </box>
  )
}
