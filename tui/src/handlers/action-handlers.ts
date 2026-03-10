import {
  bookmarkTweet,
  likeTweet,
  retweet,
  unbookmarkTweet,
  unlikeTweet,
  unretweet,
} from '../fetcher'
import type { AppState } from '../state'

export function createActionHandlers(state: AppState) {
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

  return {
    doAction,
    // Convenience wrappers for the keyboard handler
    like: () => doAction(likeTweet, 'Liked!', 'Liking'),
    unlike: () => doAction(unlikeTweet, 'Unliked', 'Unliking'),
    doRetweet: () => doAction(retweet, 'Retweeted!', 'Retweeting'),
    doUnretweet: () => doAction(unretweet, 'Unretweeted', 'Unretweeting'),
    bookmark: () => doAction(bookmarkTweet, 'Bookmarked!', 'Bookmarking'),
    unbookmark: () => doAction(unbookmarkTweet, 'Unbookmarked', 'Unbookmarking'),
  }
}
