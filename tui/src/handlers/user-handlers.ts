import { fetchUser, fetchUserPosts } from '../fetcher'
import type { AppState } from '../state'
import { userPostsStatus, userStatus } from '../status'

export function createUserHandlers(state: AppState) {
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
      state.setStatus('Error loading user — Esc back, q quit')
    }
    state.setLoading(false)
  }

  async function loadUserPosts(screenName: string) {
    state.setLoading(true)
    state.setError('')
    state.setFeedSource('user-posts')
    state.setUserPostsTarget(screenName)
    state.setSearchQuery(`@${screenName}'s posts`)
    state.setStatus(`Loading @${screenName}'s posts...`)
    state.setCursor(null)

    const result = await fetchUserPosts(screenName, 50)

    if (result.success) {
      state.setTweets(result.data)
      state.setSelectedTweetIdx(0)
      state.setListScrollTop(0)
      state.setView('feed')
      state.setCursor(result.cursor ?? null)
      state.setStatus(userPostsStatus(result.data.length, screenName, !!result.cursor))
    } else {
      state.setError(result.error ?? 'Unknown error')
      state.setView('feed')
      state.setStatus('Error loading posts — Esc back, q quit')
    }
    state.setLoading(false)
  }

  return { loadUser, loadUserPosts }
}
