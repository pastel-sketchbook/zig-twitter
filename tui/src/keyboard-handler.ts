import type { Handlers } from './handlers'
import type { AppState } from './state'
import { bookmarkStatus, detailStatus, feedStatus, searchStatus, userPostsStatus } from './status'

export function createKeyboardHandler(state: AppState, handlers: Handlers, quit: () => void) {
  return (key: { name?: string; sequence?: string; ctrl?: boolean; meta?: boolean }) => {
    const { name, sequence } = key

    // Global force-quit: Ctrl+C always works regardless of input mode
    if (key.ctrl && name === 'c') {
      quit()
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

/// Scroll so the focused row stays at or above the vertical midpoint.
function scrollToCenter(idx: number, state: AppState) {
  const rowHeight = 3
  const visibleHeight = state.dimensions().height - 5
  const mid = Math.floor(visibleHeight / 2)
  const targetScroll = Math.max(0, idx * rowHeight - mid)
  state.setListScrollTop(targetScroll)
}
