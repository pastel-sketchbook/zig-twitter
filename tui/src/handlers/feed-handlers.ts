import {
  fetchBookmarks,
  fetchFeed,
  fetchSearch,
  fetchTweetDetail,
  fetchUserPosts,
} from '../fetcher'
import type { AppState } from '../state'
import { bookmarkStatus, detailStatus, feedStatus, searchStatus, userPostsStatus } from '../status'

export function createFeedHandlers(state: AppState) {
  async function loadFeed() {
    state.setLoading(true)
    state.setError('')
    state.setStatus('Loading feed...')
    state.setFeedSource('timeline')
    state.setCursor(null)

    const result = await fetchFeed(state.feedType(), 50)

    if (result.success) {
      state.setTweets(result.data)
      state.setSelectedTweetIdx(0)
      state.setListScrollTop(0)
      state.setCursor(result.cursor ?? null)
      state.setStatus(feedStatus(result.data.length, !!result.cursor))
    } else {
      state.setError(result.error ?? 'Unknown error')
      state.setStatus('Error — R refresh, q quit')
    }
    state.setLoading(false)
  }

  async function loadBookmarks() {
    state.setLoading(true)
    state.setError('')
    state.setStatus('Loading bookmarks...')
    state.setFeedSource('bookmarks')
    state.setCursor(null)

    const result = await fetchBookmarks(50)

    if (result.success) {
      state.setTweets(result.data)
      state.setSelectedTweetIdx(0)
      state.setListScrollTop(0)
      state.setView('feed')
      state.setCursor(result.cursor ?? null)
      state.setStatus(bookmarkStatus(result.data.length, !!result.cursor))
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
    state.setCursor(null)

    const result = await fetchSearch(query, undefined, 50)

    if (result.success) {
      state.setTweets(result.data)
      state.setSelectedTweetIdx(0)
      state.setListScrollTop(0)
      state.setView('feed')
      state.setCursor(result.cursor ?? null)
      state.setStatus(searchStatus(result.data.length, query, !!result.cursor))
    } else {
      state.setError(result.error ?? 'Unknown error')
      state.setView('feed')
      state.setStatus('Search failed — s retry, Esc back, q quit')
    }
    state.setLoading(false)
  }

  async function loadMore() {
    const currentCursor = state.cursor()
    if (!currentCursor) return

    state.setLoading(true)
    state.setStatus('Loading more...')

    const source = state.feedSource()
    let result: Awaited<ReturnType<typeof fetchFeed>>

    if (source === 'timeline') {
      result = await fetchFeed(state.feedType(), 50, currentCursor)
    } else if (source === 'bookmarks') {
      result = await fetchBookmarks(50, currentCursor)
    } else if (source === 'search') {
      result = await fetchSearch(state.searchQuery(), undefined, 50, currentCursor)
    } else if (source === 'user-posts') {
      result = await fetchUserPosts(state.userPostsTarget(), 50, currentCursor)
    } else {
      state.setLoading(false)
      return
    }

    if (result.success) {
      const existing = state.tweets()
      const combined = [...existing, ...result.data]
      state.setTweets(combined)
      state.setCursor(result.cursor ?? null)

      const hasMore = !!result.cursor
      if (source === 'bookmarks') {
        state.setStatus(bookmarkStatus(combined.length, hasMore))
      } else if (source === 'search') {
        state.setStatus(searchStatus(combined.length, state.searchQuery(), hasMore))
      } else if (source === 'user-posts') {
        state.setStatus(userPostsStatus(combined.length, state.userPostsTarget(), hasMore))
      } else {
        state.setStatus(feedStatus(combined.length, hasMore))
      }
    } else {
      state.setError(result.error ?? 'Unknown error')
      state.setStatus('Error loading more — m retry, q quit')
    }
    state.setLoading(false)
  }

  async function loadQuotedTweet(tweetId: string) {
    const currentTweet = state.selectedTweet()
    if (!currentTweet) return

    state.setLoading(true)
    state.setStatus('Loading quoted tweet...')

    const result = await fetchTweetDetail(tweetId)

    if (result.success && result.data.length > 0) {
      const quoted = result.data[0]
      if (!quoted) return
      state.setDetailStack([
        ...state.detailStack(),
        {
          tweet: currentTweet,
          tweets: state.tweets(),
          selectedIdx: state.selectedTweetIdx(),
          scrollTop: state.listScrollTop(),
        },
      ])
      state.setSelectedTweet(quoted)
      state.setStatus(detailStatus())
    } else {
      state.setSuccessStatus(result.error ?? 'Could not load quoted tweet')
    }
    state.setLoading(false)
  }

  async function loadReplies() {
    const tweet = state.tweets()[state.selectedTweetIdx()]
    if (!tweet) return

    state.setDetailReplies([])
    state.setStatus('Loading replies...')

    const result = await fetchTweetDetail(tweet.id)

    if (result.success) {
      const replies = result.data.slice(1)
      state.setDetailReplies(replies)
      state.setSuccessStatus(`${replies.length} repl${replies.length === 1 ? 'y' : 'ies'}`)
    } else {
      state.setSuccessStatus(result.error ?? 'Could not load replies')
    }
  }

  return { loadFeed, loadBookmarks, loadSearch, loadMore, loadQuotedTweet, loadReplies }
}
