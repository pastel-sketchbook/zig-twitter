import type { AppState } from '../state'

interface HeaderProps {
  state: AppState
  version: string
}

// Pastel rainbow palette for "zig-twitter" branding
const RAINBOW_PASTEL = [
  [244, 160, 160], // soft red
  [244, 196, 154], // peach
  [244, 225, 154], // butter yellow
  [168, 230, 163], // mint green
  [163, 213, 244], // sky blue
  [184, 163, 244], // lavender
  [232, 163, 232], // soft pink
  [244, 160, 192], // rose
  [163, 244, 224], // aqua
  [196, 244, 163], // lime
  [244, 196, 224], // blush
] as const

function rainbowBrand(): string {
  const name = 'zig-twitter'
  const bold = '\x1b[1m'
  const reset = '\x1b[0m'
  const chars = name
    .split('')
    .map((ch, i) => {
      const [r, g, b] = RAINBOW_PASTEL[i % RAINBOW_PASTEL.length]
      return `\x1b[38;2;${r};${g};${b}m${ch}`
    })
    .join('')
  return `${bold}${chars}${reset}`
}

const BRAND = rainbowBrand()

export function Header(props: HeaderProps) {
  const { state, version } = props
  const theme = () => state.theme()

  const headerText = () => {
    const feedLabel = state.feedType() === 'for_you' ? 'For You' : 'Following'
    const dims = `${state.dimensions().width}x${state.dimensions().height}`

    if (state.view() === 'feed') {
      const source = state.feedSource()
      if (source === 'bookmarks') {
        return `${BRAND} — Bookmarks — ${dims}`
      }
      if (source === 'search') {
        const query = state.searchQuery()
        return `${BRAND} — Search: "${query}" — ${dims}`
      }
      return `${BRAND} — ${feedLabel} — ${dims}`
    }
    if (state.view() === 'search') {
      const query = state.searchQuery()
      return `${BRAND} — Search: ${query || '...'}`
    }
    if (state.view() === 'user') {
      const user = state.userProfile()
      return `${BRAND} — @${user?.screenName || '...'}`
    }
    if (state.view() === 'detail') {
      const tweet = state.selectedTweet()
      return `${BRAND} — Tweet by @${tweet?.authorHandle || '...'}`
    }
    return BRAND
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
      <text fg={theme().mutedFg}>
        {version} [{themeName()}]
      </text>
    </box>
  )
}
