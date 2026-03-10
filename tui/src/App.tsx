import { useKeyboard, usePaste, useTerminalDimensions } from '@opentui/solid'
import { onMount } from 'solid-js'
import { Header } from './components/Header'
import { InputDialog } from './components/InputDialog'
import { StatusBar } from './components/StatusBar'
import { TweetDetailView } from './components/TweetDetailView'
import { TweetListView } from './components/TweetListView'
import { UserProfileView } from './components/UserProfileView'
import {
  bookmarkTweet,
  fetchBookmarks,
  fetchFeed,
  fetchSearch,
  fetchUser,
  fetchUserPosts,
  likeTweet,
  retweet,
  unbookmarkTweet,
  unlikeTweet,
  unretweet,
} from './fetcher'
import { createAppState } from './state'
import { loadAllThemes, resolveInitialThemeIdx } from './theme-loader'

const APP_VERSION = 'v0.1.0'

function feedStatus(count: number): string {
  return `${count} tweet${count === 1 ? '' : 's'} — ↑/↓ navigate, Enter detail, f feed type, B bookmarks, s search, R refresh, T theme, q quit`
}

function bookmarkStatus(count: number): string {
  return `${count} bookmark${count === 1 ? '' : 's'} — ↑/↓ navigate, Enter detail, Esc back to feed, T theme, q quit`
}

function searchStatus(count: number, query: string): string {
  return `${count} result${count === 1 ? '' : 's'} for "${query}" — ↑/↓ navigate, Enter detail, Esc back, s new search, q quit`
}

function detailStatus(): string {
  return 'Tweet detail — Esc back, u author profile, l like, L unlike, r retweet, R unretweet, b bookmark, B unbookmark, q quit'
}

function userStatus(name: string): string {
  return `@${name} — Esc back, p view posts, q quit`
}

const App = () => {
  const dimensions = useTerminalDimensions()

  const state = createAppState()

  state.setDimensions(dimensions)

  // --- Feed loader ---
  async function loadFeed() {
    state.setLoading(true)
    state.setError('')
    state.setStatus('Loading feed...')
    state.setFeedSource('timeline')

    const result = await fetchFeed(state.feedType(), 50)

    if (result.success) {
      state.setTweets(result.data)
      state.setSelectedTweetIdx(0)
      state.setListScrollTop(0)
      state.setStatus(feedStatus(result.data.length))
    } else {
      state.setError(result.error ?? 'Unknown error')
      state.setStatus(`Error — R refresh, q quit`)
    }
    state.setLoading(false)
  }

  async function loadBookmarks() {
    state.setLoading(true)
    state.setError('')
    state.setStatus('Loading bookmarks...')
    state.setFeedSource('bookmarks')

    const result = await fetchBookmarks(50)

    if (result.success) {
      state.setTweets(result.data)
      state.setSelectedTweetIdx(0)
      state.setListScrollTop(0)
      state.setView('feed')
      state.setStatus(bookmarkStatus(result.data.length))
    } else {
      state.setError(result.error ?? 'Unknown error')
      state.setStatus('Error loading bookmarks — Esc back, q quit')
    }
    state.setLoading(false)
  }

  async function loadSearch(query: string) {
    state.setLoading(true)
    state.setError('')
    state.setSearchQuery(query)
    state.setFeedSource('search')
    state.setView('search')
    state.setStatus(`Searching "${query}"...`)

    const result = await fetchSearch(query, undefined, 50)

    if (result.success) {
      state.setTweets(result.data)
      state.setSelectedTweetIdx(0)
      state.setListScrollTop(0)
      state.setView('feed')
      state.setStatus(searchStatus(result.data.length, query))
    } else {
      state.setError(result.error ?? 'Unknown error')
      state.setView('feed')
      state.setStatus('Search failed — s retry, Esc back, q quit')
    }
    state.setLoading(false)
  }

  async function loadUser(screenName: string) {
    state.setLoading(true)
    state.setError('')
    state.setStatus(`Loading @${screenName}...`)

    const result = await fetchUser(screenName)

    if (result.success && result.data) {
      state.setUserProfile(result.data)
      state.setView('user')
      state.setStatus(userStatus(screenName))
    } else {
      state.setError(result.error ?? 'Unknown error')
      state.setStatus(`Error loading user — Esc back, q quit`)
    }
    state.setLoading(false)
  }

  async function loadUserPosts(screenName: string) {
    state.setLoading(true)
    state.setError('')
    state.setFeedSource('search') // reuse search source to show "user posts" context
    state.setSearchQuery(`@${screenName}'s posts`)
    state.setStatus(`Loading @${screenName}'s posts...`)

    const result = await fetchUserPosts(screenName, 50)

    if (result.success) {
      state.setTweets(result.data)
      state.setSelectedTweetIdx(0)
      state.setListScrollTop(0)
      state.setView('feed')
      state.setStatus(
        `${result.data.length} post${result.data.length === 1 ? '' : 's'} by @${screenName} — ↑/↓ navigate, Enter detail, Esc back, q quit`
      )
    } else {
      state.setError(result.error ?? 'Unknown error')
      state.setView('feed')
      state.setStatus(`Error loading posts — Esc back, q quit`)
    }
    state.setLoading(false)
  }

  // --- Write action helpers ---
  async function doAction(
    actionFn: (id: string) => Promise<{ success: boolean; error?: string }>,
    successMsg: string,
    failPrefix: string
  ) {
    const tweet = state.selectedTweet()
    if (!tweet) return
    state.setStatus(`${failPrefix}...`)
    const result = await actionFn(tweet.id)
    if (result.success) {
      state.setSuccessStatus(successMsg)
    } else {
      state.setSuccessStatus(`${failPrefix} failed: ${result.error ?? 'unknown'}`)
    }
  }

  // --- Keyboard ---
  useKeyboard((event) => {
    const { name, sequence } = event

    // Global force-quit: Ctrl+C always works regardless of input mode
    if (event.ctrl && name === 'c') {
      process.exit(0)
    }

    // Input mode: route keys to input dialog
    if (state.inputMode() !== 'none') {
      if (name === 'escape') {
        state.setInputMode('none')
        state.setInputValue('')
        state.setStatus(feedStatus(state.tweets().length))
        return
      }
      if (name === 'return') {
        const value = state.inputValue().trim()
        state.setInputMode('none')
        state.setInputValue('')
        if (value) {
          void loadSearch(value)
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
        return
      }
      return
    }

    // Global keys
    if (sequence === 'q') {
      process.exit(0)
    }

    if (sequence === 'T') {
      const next = state.cycleTheme()
      if (next) {
        state.setSuccessStatus(`Theme: ${next.name}`)
      }
      return
    }

    if (state.view() === 'feed') {
      const tweets = state.tweets()

      // Esc returns to timeline from bookmarks/search
      if (name === 'escape' && state.feedSource() !== 'timeline') {
        void loadFeed()
        return
      }

      if (name === 'up' || sequence === 'k') {
        const newIdx = Math.max(0, state.selectedTweetIdx() - 1)
        state.setSelectedTweetIdx(newIdx)
        // Each tweet row is ~3 lines; scroll up if selected item is above viewport
        const rowHeight = 3
        const currentScroll = state.listScrollTop()
        if (newIdx * rowHeight < currentScroll) {
          state.setListScrollTop(newIdx * rowHeight)
        }
        return
      }
      if (name === 'down' || sequence === 'j') {
        const newIdx = Math.min(tweets.length - 1, state.selectedTweetIdx() + 1)
        state.setSelectedTweetIdx(newIdx)
        // Scroll down if selected item is below viewport
        const rowHeight = 3
        const currentScroll = state.listScrollTop()
        const visibleHeight = state.dimensions().height - 5 // header + gaps + status bar
        if ((newIdx + 1) * rowHeight > currentScroll + visibleHeight) {
          state.setListScrollTop((newIdx + 1) * rowHeight - visibleHeight)
        }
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
        void loadFeed()
        return
      }
      if (sequence === 'R') {
        void loadFeed()
        return
      }
      if (sequence === 'B') {
        void loadBookmarks()
        return
      }
      if (sequence === 's') {
        state.setInputMode('search')
        state.setInputValue('')
        state.setInputPrompt('Search Twitter:')
        state.setStatus('Type search query — Enter search, Esc cancel')
        return
      }
    }

    if (state.view() === 'detail') {
      if (name === 'escape') {
        state.setView('feed')
        state.setSelectedTweet(null)
        // Restore status appropriate to the current feed source
        const count = state.tweets().length
        const source = state.feedSource()
        if (source === 'bookmarks') {
          state.setStatus(bookmarkStatus(count))
        } else if (source === 'search') {
          state.setStatus(searchStatus(count, state.searchQuery()))
        } else {
          state.setStatus(feedStatus(count))
        }
        return
      }
      if (sequence === 'l') {
        void doAction(likeTweet, 'Liked!', 'Liking')
        return
      }
      if (sequence === 'L') {
        void doAction(unlikeTweet, 'Unliked', 'Unliking')
        return
      }
      if (sequence === 'r') {
        void doAction(retweet, 'Retweeted!', 'Retweeting')
        return
      }
      if (sequence === 'R') {
        void doAction(unretweet, 'Unretweeted', 'Unretweeting')
        return
      }
      if (sequence === 'b') {
        void doAction(bookmarkTweet, 'Bookmarked!', 'Bookmarking')
        return
      }
      if (sequence === 'B') {
        void doAction(unbookmarkTweet, 'Unbookmarked', 'Unbookmarking')
        return
      }
      if (sequence === 'u') {
        const tweet = state.selectedTweet()
        if (tweet) {
          void loadUser(tweet.authorHandle)
        }
        return
      }
    }

    if (state.view() === 'user') {
      if (name === 'escape') {
        // Return to the previous view (detail if we came from detail, else feed)
        const tweet = state.selectedTweet()
        if (tweet) {
          state.setView('detail')
          state.setStatus(detailStatus())
        } else {
          state.setView('feed')
          state.setStatus(feedStatus(state.tweets().length))
        }
        state.setUserProfile(null)
        return
      }
      if (sequence === 'p') {
        const user = state.userProfile()
        if (user) {
          void loadUserPosts(user.screenName)
        }
        return
      }
    }
  })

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
    } catch {
      // Theme loading is non-critical; built-in default already set
    }

    // Load feed
    await loadFeed()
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

      <box flexDirection="column" width="100%" flexGrow={1}>
        <TweetListView state={state} />
        <TweetDetailView state={state} />
        <UserProfileView state={state} />
      </box>

      <box height={1} width="100%" backgroundColor={state.theme().bg} />

      <StatusBar state={state} />

      <InputDialog state={state} />
    </box>
  )
}

export default App
