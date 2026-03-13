import type { Handlers } from './handlers'
import type { AppState, MediaItem, Tweet } from './state'
import { bookmarkStatus, detailStatus, feedStatus, searchStatus, userPostsStatus } from './status'

export function createKeyboardHandler(state: AppState, handlers: Handlers, quit: () => void) {
  return (key: { name?: string; sequence?: string; ctrl?: boolean; meta?: boolean }) => {
    const { name, sequence } = key

    // Global force-quit: Ctrl+C always works regardless of input mode
    if (key.ctrl && name === 'c') {
      quit()
      return
    }

    // Media overlay mode: route keys based on viewer mode
    if (state.mediaOverlayOpen()) {
      const mode = state.mediaViewerMode()
      if (mode === 'image') {
        handleImageViewer(key, state)
      } else if (mode === 'video') {
        handleVideoPlayer(key, state)
      } else {
        handleMediaOverlay(key, state)
      }
      return
    }

    // Input mode: route keys to input dialog
    if (state.inputMode() !== 'none') {
      handleInputMode(key, state, handlers)
      return
    }

    // Global keys
    if (sequence === 'q') {
      quit()
      return
    }

    if (sequence === 'T') {
      const next = state.cycleTheme()
      if (next) {
        const themes = state.allThemes()
        const idx = state.currentThemeIdx()
        state.setSuccessStatus(`Theme: ${next.name} (${idx + 1}/${themes.length})`)
      }
      return
    }

    if (state.view() === 'feed') {
      handleFeedView(key, state, handlers)
    } else if (state.view() === 'detail') {
      handleDetailView(key, state, handlers)
    } else if (state.view() === 'user') {
      handleUserView(key, state, handlers)
    }
  }
}

function handleInputMode(
  key: { name?: string; sequence?: string },
  state: AppState,
  handlers: Handlers
) {
  const { name, sequence } = key

  if (name === 'escape') {
    state.setInputMode('none')
    state.setInputValue('')
    state.setStatus(currentFeedStatus(state))
    return
  }
  if (name === 'return') {
    const value = state.inputValue().trim()
    state.setInputMode('none')
    state.setInputValue('')
    if (value) {
      void handlers.loadSearch(value)
    }
    return
  }
  if (name === 'backspace') {
    state.setInputValue((prev) => prev.slice(0, -1))
    return
  }
  // Printable character
  if (sequence && sequence.length === 1 && sequence.charCodeAt(0) >= 32) {
    state.setInputValue((prev) => prev + sequence)
  }
}

function handleFeedView(
  key: { name?: string; sequence?: string },
  state: AppState,
  handlers: Handlers
) {
  const { name, sequence } = key
  const tweets = state.tweets()

  // Tab toggles active pane
  if (name === 'tab') {
    state.setActivePane(state.activePane() === 'left' ? 'right' : 'left')
    return
  }

  // Esc returns to timeline from bookmarks/search
  if (name === 'escape' && state.feedSource() !== 'timeline') {
    void handlers.loadFeed()
    return
  }

  if (name === 'up' || sequence === 'k') {
    if (state.activePane() === 'right') {
      state.setDetailScrollTop(Math.max(0, state.detailScrollTop() - 1))
      return
    }
    const newIdx = Math.max(0, state.selectedTweetIdx() - 1)
    state.setSelectedTweetIdx(newIdx)
    state.setDetailReplies([])
    state.setDetailScrollTop(0)
    scrollToCenter(newIdx, state)
    return
  }
  if (name === 'down' || sequence === 'j') {
    if (state.activePane() === 'right') {
      state.setDetailScrollTop(state.detailScrollTop() + 1)
      return
    }
    const newIdx = Math.min(tweets.length - 1, state.selectedTweetIdx() + 1)
    state.setSelectedTweetIdx(newIdx)
    state.setDetailReplies([])
    state.setDetailScrollTop(0)
    scrollToCenter(newIdx, state)
    return
  }
  if (name === 'return') {
    const tweet = tweets[state.selectedTweetIdx()]
    if (tweet) {
      state.setSelectedTweet(tweet)
      state.setView('detail')
      state.setStatus(detailStatus())
    }
    return
  }
  if (sequence === 'f') {
    const next = state.feedType() === 'for_you' ? 'following' : 'for_you'
    state.setFeedType(next)
    state.setSuccessStatus(`Feed: ${next === 'for_you' ? 'For You' : 'Following'}`)
    void handlers.loadFeed()
    return
  }
  if (sequence === 'R') {
    void handlers.loadFeed()
    return
  }
  if (sequence === 'B') {
    void handlers.loadBookmarks()
    return
  }
  if (sequence === 'r') {
    void handlers.loadReplies()
    return
  }
  // Search disabled — requires X-Client-Transaction-Id protocol (not yet implemented)
  // if (sequence === 's') {
  //   state.setInputMode('search')
  //   state.setInputValue('')
  //   state.setInputPrompt('Search Twitter:')
  //   state.setStatus('Type search query — Enter search, Esc cancel')
  //   return
  // }
  if (sequence === 'm') {
    if (state.cursor()) {
      void handlers.loadMore()
    }
  }
}

function handleDetailView(
  key: { name?: string; sequence?: string },
  state: AppState,
  handlers: Handlers
) {
  const { name, sequence } = key

  if (name === 'escape') {
    const stack = state.detailStack()
    if (stack.length > 0) {
      const entry = stack[stack.length - 1]
      if (!entry) return
      state.setDetailStack(stack.slice(0, -1))
      state.setSelectedTweet(entry.tweet)
      state.setTweets(entry.tweets)
      state.setSelectedTweetIdx(entry.selectedIdx)
      state.setListScrollTop(entry.scrollTop)
      state.setStatus(detailStatus())
    } else {
      state.setView('feed')
      state.setSelectedTweet(null)
      state.setStatus(currentFeedStatus(state))
    }
    return
  }
  if (sequence === 'Q') {
    const tweet = state.selectedTweet()
    if (tweet?.quotedTweet) {
      void handlers.loadQuotedTweet(tweet.quotedTweet.id)
    }
    return
  }
  if (sequence === 'l') {
    void handlers.like()
    return
  }
  if (sequence === 'L') {
    void handlers.unlike()
    return
  }
  if (sequence === 'r') {
    void handlers.doRetweet()
    return
  }
  if (sequence === 'R') {
    void handlers.doUnretweet()
    return
  }
  if (sequence === 'b') {
    void handlers.bookmark()
    return
  }
  if (sequence === 'B') {
    void handlers.unbookmark()
    return
  }
  if (sequence === 'o') {
    const tweet = state.selectedTweet()
    if (tweet) {
      const items = buildMediaItems(tweet)
      if (items.length > 0) {
        state.setMediaItems(items)
        state.setMediaSelectedIdx(0)
        state.setMediaViewerMode('list')
        state.setMediaViewerIdx(0)
        state.setMediaOverlayOpen(true)
      }
    }
    return
  }
  if (sequence === 'u') {
    const tweet = state.selectedTweet()
    if (tweet) {
      void handlers.loadUser(tweet.authorHandle)
    }
  }
}

function handleUserView(
  key: { name?: string; sequence?: string },
  state: AppState,
  handlers: Handlers
) {
  const { name, sequence } = key

  if (name === 'escape') {
    const tweet = state.selectedTweet()
    if (tweet) {
      state.setView('detail')
      state.setStatus(detailStatus())
    } else {
      state.setView('feed')
      state.setStatus(currentFeedStatus(state))
    }
    state.setUserProfile(null)
    return
  }
  if (sequence === 'p') {
    const user = state.userProfile()
    if (user) {
      void handlers.loadUserPosts(user.screenName)
    }
  }
}

/// Returns the correct status string for the current feed source, respecting cursor state.
function currentFeedStatus(state: AppState): string {
  const count = state.tweets().length
  const hasMore = !!state.cursor()
  const source = state.feedSource()

  if (source === 'bookmarks') {
    return bookmarkStatus(count, hasMore)
  }
  if (source === 'search') {
    return searchStatus(count, state.searchQuery(), hasMore)
  }
  if (source === 'user-posts') {
    return userPostsStatus(count, state.userPostsTarget(), hasMore)
  }
  return feedStatus(count, hasMore)
}

function handleMediaOverlay(key: { name?: string; sequence?: string }, state: AppState) {
  const { name, sequence } = key
  const items = state.mediaItems()

  if (name === 'escape' || sequence === 'o') {
    state.setMediaOverlayOpen(false)
    state.setMediaViewerMode('list')
    return
  }
  if (name === 'up' || sequence === 'k') {
    state.setMediaSelectedIdx(Math.max(0, state.mediaSelectedIdx() - 1))
    return
  }
  if (name === 'down' || sequence === 'j') {
    state.setMediaSelectedIdx(Math.min(items.length - 1, state.mediaSelectedIdx() + 1))
    return
  }
  if (name === 'return') {
    const item = items[state.mediaSelectedIdx()]
    if (!item) return

    if (item.kind === 'photo') {
      // Switch to image viewer mode
      const imageItems = items.filter((m) => m.kind === 'photo')
      const imageIdx = imageItems.indexOf(item)
      state.setMediaViewerIdx(Math.max(0, imageIdx))
      state.setMediaViewerMode('image')
      return
    }
    if (item.kind === 'video' || item.kind === 'gif' || item.kind === 'youtube') {
      // Switch to video player mode
      const videoItems = items.filter(
        (m) => m.kind === 'video' || m.kind === 'gif' || m.kind === 'youtube'
      )
      const videoIdx = videoItems.indexOf(item)
      state.setMediaViewerIdx(Math.max(0, videoIdx))
      state.setMediaViewerMode('video')
      return
    }
    // For plain links, open in browser directly
    openInBrowser(item.url)
    state.setMediaOverlayOpen(false)
    state.setMediaViewerMode('list')
  }
}

function handleImageViewer(key: { name?: string; sequence?: string }, state: AppState) {
  const { name, sequence } = key
  const imageItems = state.mediaItems().filter((m) => m.kind === 'photo')

  if (name === 'escape') {
    // Go back to media list
    state.setMediaViewerMode('list')
    return
  }
  if (name === 'left' || sequence === 'h') {
    state.setMediaViewerIdx(Math.max(0, state.mediaViewerIdx() - 1))
    return
  }
  if (name === 'right' || sequence === 'l') {
    state.setMediaViewerIdx(Math.min(imageItems.length - 1, state.mediaViewerIdx() + 1))
    return
  }
  if (name === 'return') {
    // Open current image in system viewer
    const item = imageItems[state.mediaViewerIdx()]
    if (item) {
      openInBrowser(item.url)
    }
  }
}

function handleVideoPlayer(key: { name?: string; sequence?: string }, state: AppState) {
  const { name, sequence } = key
  const videoItems = state
    .mediaItems()
    .filter((m) => m.kind === 'video' || m.kind === 'gif' || m.kind === 'youtube')

  if (name === 'escape') {
    // Go back to media list
    state.setMediaViewerMode('list')
    return
  }
  if (name === 'left' || sequence === 'h') {
    state.setMediaViewerIdx(Math.max(0, state.mediaViewerIdx() - 1))
    return
  }
  if (name === 'right' || sequence === 'l') {
    state.setMediaViewerIdx(Math.min(videoItems.length - 1, state.mediaViewerIdx() + 1))
    return
  }
  if (sequence === 'p') {
    // Play with mpv
    const item = videoItems[state.mediaViewerIdx()]
    if (item) {
      playWithMpv(item.url, state)
    }
    return
  }
  if (name === 'return') {
    // Open in browser
    const item = videoItems[state.mediaViewerIdx()]
    if (item) {
      openInBrowser(item.url)
    }
  }
}

function openInBrowser(url: string) {
  try {
    Bun.spawn(['open', url], { stdout: 'ignore', stderr: 'ignore' })
  } catch (_e: unknown) {
    // best-effort
  }
}

function playWithMpv(url: string, state: AppState) {
  state.setMediaPlayerLoading(true)
  try {
    Bun.spawn(['mpv', '--force-window=yes', url], { stdout: 'ignore', stderr: 'ignore' })
  } catch (_e: unknown) {
    // mpv not installed or failed — fall back to browser
    openInBrowser(url)
  }
  // Auto-dismiss loading animation after 3 seconds (cosmetic — we can't detect mpv readiness)
  setTimeout(() => {
    state.setMediaPlayerLoading(false)
  }, 3000)
}

function isYouTubeUrl(url: string): boolean {
  return url.includes('youtube.com') || url.includes('youtu.be')
}

function buildMediaItems(tweet: Tweet): MediaItem[] {
  const items: MediaItem[] = []

  for (const m of tweet.media) {
    const dims = m.width && m.height ? ` (${m.width}×${m.height})` : ''
    if (m.type === 'photo') {
      items.push({ label: `Image${dims} — ${m.url}`, url: m.url, kind: 'photo' })
    } else if (m.type === 'video') {
      items.push({ label: `Video${dims} — ${m.url}`, url: m.url, kind: 'video' })
    } else if (m.type === 'animated_gif') {
      items.push({ label: `GIF${dims} — ${m.url}`, url: m.url, kind: 'gif' })
    }
  }

  for (const url of tweet.urls) {
    if (isYouTubeUrl(url)) {
      items.push({ label: `YouTube — ${url}`, url, kind: 'youtube' })
    } else {
      items.push({ label: url, url, kind: 'link' })
    }
  }

  return items
}

/// Scroll so the focused row stays at or above the vertical midpoint.
function scrollToCenter(idx: number, state: AppState) {
  const rowHeight = 3
  const visibleHeight = state.dimensions().height - 5
  const mid = Math.floor(visibleHeight / 2)
  const targetScroll = Math.max(0, idx * rowHeight - mid)
  state.setListScrollTop(targetScroll)
}
