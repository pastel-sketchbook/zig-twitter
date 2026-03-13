import { createSignal } from 'solid-js'
import type { Theme } from './theme'
import { darkTheme } from './theme'
import type { NamedTheme } from './theme-loader'
import { saveThemePref } from './theme-loader'

export type View = 'feed' | 'detail' | 'user' | 'search'
export type FeedType = 'for_you' | 'following'

export interface Tweet {
  id: string
  text: string
  authorName: string
  authorHandle: string
  authorVerified: boolean
  likes: number
  retweets: number
  replies: number
  views: number
  createdAt: string
  isRetweet: boolean
  retweetedBy?: string
  quotedTweet?: Tweet
  score: number
  media: Array<{ type: string; url: string; width: number | null; height: number | null }>
  urls: string[]
}

export interface UserProfile {
  id: string
  name: string
  screenName: string
  bio: string
  location: string
  url: string
  followersCount: number
  followingCount: number
  tweetsCount: number
  likesCount: number
  verified: boolean
  profileImageUrl: string
  createdAt: string
}

export interface DetailStackEntry {
  tweet: Tweet
  tweets: Tweet[]
  selectedIdx: number
  scrollTop: number
}

export interface MediaItem {
  label: string
  url: string
  kind: 'photo' | 'video' | 'gif' | 'youtube' | 'link'
}

export type InputMode = 'none' | 'search'
export type FeedSource = 'timeline' | 'bookmarks' | 'search' | 'user-posts'
export type ActivePane = 'left' | 'right'
export type MediaViewerMode = 'list' | 'image' | 'video'

export function createAppState() {
  // View state
  const [view, setView] = createSignal<View>('feed')
  const [feedType, setFeedType] = createSignal<FeedType>('for_you')
  const [feedSource, setFeedSource] = createSignal<FeedSource>('timeline')

  // Data state
  const [tweets, setTweets] = createSignal<Tweet[]>([])
  const [selectedTweet, setSelectedTweet] = createSignal<Tweet | null>(null)
  const [detailStack, setDetailStack] = createSignal<DetailStackEntry[]>([])
  const [detailReplies, setDetailReplies] = createSignal<Tweet[]>([])
  const [userProfile, setUserProfile] = createSignal<UserProfile | null>(null)
  const [searchQuery, setSearchQuery] = createSignal('')
  const [cursor, setCursor] = createSignal<string | null>(null)
  const [userPostsTarget, setUserPostsTarget] = createSignal('')

  // Selection state
  const [selectedTweetIdx, setSelectedTweetIdx] = createSignal(0)

  // Pane focus state
  const [activePane, setActivePane] = createSignal<ActivePane>('left')

  // Scroll position state
  const [listScrollTop, setListScrollTop] = createSignal(0)
  const [detailScrollTop, setDetailScrollTop] = createSignal(0)

  // Loading and status
  const [loading, setLoading] = createSignal(true)
  const [error, setError] = createSignal('')
  const [status, setStatus] = createSignal('Loading feed...')

  // Input dialog
  const [inputMode, setInputMode] = createSignal<InputMode>('none')
  const [inputValue, setInputValue] = createSignal('')
  const [inputPrompt, setInputPrompt] = createSignal('')

  // Media overlay state
  const [mediaOverlayOpen, setMediaOverlayOpen] = createSignal(false)
  const [mediaItems, setMediaItems] = createSignal<MediaItem[]>([])
  const [mediaSelectedIdx, setMediaSelectedIdx] = createSignal(0)
  const [mediaViewerMode, setMediaViewerMode] = createSignal<MediaViewerMode>('list')
  const [mediaViewerIdx, setMediaViewerIdx] = createSignal(0)
  const [mediaPlayerLoading, setMediaPlayerLoading] = createSignal(false)

  // Terminal dimensions
  const [dimensions, setDimensions] = createSignal({ width: 80, height: 24 })

  // Theme state
  const [allThemes, setAllThemes] = createSignal<NamedTheme[]>([
    { name: 'Dark (Default)', theme: darkTheme },
  ])
  const [currentThemeIdx, setCurrentThemeIdx] = createSignal(0)
  const [theme, setTheme] = createSignal<Theme>(darkTheme)

  const cycleTheme = () => {
    const themes = allThemes()
    if (themes.length === 0) return
    const nextIdx = (currentThemeIdx() + 1) % themes.length
    const next = themes[nextIdx]
    if (!next) return
    setCurrentThemeIdx(nextIdx)
    setTheme(next.theme)
    void saveThemePref(next.name)
    return next
  }

  // Auto-dismiss timer for success messages
  let successTimer: ReturnType<typeof setTimeout> | null = null

  const setSuccessStatus = (message: string) => {
    if (successTimer) clearTimeout(successTimer)
    setStatus(message)
    successTimer = setTimeout(() => {
      if (status() === message) {
        const tweetCount = tweets().length
        const hasMore = !!cursor()
        const morePart = hasMore ? ', m more' : ''
        setStatus(
          `${tweetCount} tweet${tweetCount === 1 ? '' : 's'} — ↑/↓ navigate, Enter detail${morePart}, T theme, q quit`
        )
      }
      successTimer = null
    }, 3000)
  }

  return {
    // View state
    view,
    setView,
    feedType,
    setFeedType,
    feedSource,
    setFeedSource,

    // Data state
    tweets,
    setTweets,
    selectedTweet,
    setSelectedTweet,
    detailStack,
    setDetailStack,
    detailReplies,
    setDetailReplies,
    userProfile,
    setUserProfile,
    searchQuery,
    setSearchQuery,
    cursor,
    setCursor,
    userPostsTarget,
    setUserPostsTarget,

    // Selection state
    selectedTweetIdx,
    setSelectedTweetIdx,

    // Pane focus state
    activePane,
    setActivePane,

    // Scroll position state
    listScrollTop,
    setListScrollTop,
    detailScrollTop,
    setDetailScrollTop,

    // Loading and status
    loading,
    setLoading,
    error,
    setError,
    status,
    setStatus,

    // Input dialog
    inputMode,
    setInputMode,
    inputValue,
    setInputValue,
    inputPrompt,
    setInputPrompt,

    // Media overlay
    mediaOverlayOpen,
    setMediaOverlayOpen,
    mediaItems,
    setMediaItems,
    mediaSelectedIdx,
    setMediaSelectedIdx,
    mediaViewerMode,
    setMediaViewerMode,
    mediaViewerIdx,
    setMediaViewerIdx,
    mediaPlayerLoading,
    setMediaPlayerLoading,

    // Terminal dimensions
    dimensions,
    setDimensions,

    // Theme state
    allThemes,
    setAllThemes,
    currentThemeIdx,
    setCurrentThemeIdx,
    theme,
    setTheme,
    cycleTheme,

    // Auto-dismiss success status
    setSuccessStatus,
  }
}

export type AppState = ReturnType<typeof createAppState>
