// Data fetcher: shells out to the zig-twitter CLI binary and parses JSON output.

import { resolve } from 'node:path'
import type { Tweet, UserProfile } from './state'

// Resolve the zig-twitter binary relative to the tui/ directory.
function getBinaryPath(): string {
  return resolve(import.meta.dir, '../../zig-out/bin/zig-twitter')
}

interface ExecResult {
  stdout: string
  stderr: string
  exitCode: number
}

async function exec(args: string[]): Promise<ExecResult> {
  const bin = getBinaryPath()
  try {
    const proc = Bun.spawn([bin, ...args], {
      stdout: 'pipe',
      stderr: 'pipe',
    })

    const [stdout, stderr] = await Promise.all([
      new Response(proc.stdout).text(),
      new Response(proc.stderr).text(),
    ])
    const exitCode = await proc.exited

    return { stdout, stderr, exitCode }
  } catch (e: unknown) {
    const msg = e instanceof Error ? e.message : String(e)
    return { stdout: '', stderr: `Error: ${msg}`, exitCode: 1 }
  }
}

// --- JSON type mirrors (matching Zig serialization output) ---

interface RawTweet {
  id: string
  text: string
  createdAt: string
  isRetweet: boolean
  lang: string
  score: number
  retweetedBy: string | null
  author: {
    id: string
    name: string
    screenName: string
    profileImageUrl: string
    verified: boolean
  }
  metrics: {
    likes: number
    retweets: number
    replies: number
    quotes: number
    views: number
    bookmarks: number
  }
  media: Array<{
    type: string
    url: string
    width: number | null
    height: number | null
  }>
  urls: string[]
  quotedTweet?: {
    id: string
    text: string
    author: {
      screenName: string
      name: string
    }
  }
}

interface RawUserProfile {
  id: string
  name: string
  screenName: string
  bio: string
  location: string
  url: string
  followers: number
  following: number
  tweets: number
  likes: number
  verified: boolean
  profileImageUrl: string
  createdAt: string
}

// Paginated response wrappers from the CLI --json output.
interface PaginatedTweetsResponse {
  tweets: RawTweet[]
  cursor: string | null
}

interface PaginatedUsersResponse {
  users: RawUserProfile[]
  cursor: string | null
}

function mapTweet(raw: RawTweet): Tweet {
  return {
    id: raw.id,
    text: raw.text,
    authorName: raw.author.name,
    authorHandle: raw.author.screenName,
    authorVerified: raw.author.verified,
    likes: raw.metrics.likes,
    retweets: raw.metrics.retweets,
    replies: raw.metrics.replies,
    views: raw.metrics.views,
    createdAt: raw.createdAt,
    isRetweet: raw.isRetweet,
    retweetedBy: raw.retweetedBy ?? undefined,
    quotedTweet: raw.quotedTweet
      ? {
          id: raw.quotedTweet.id,
          text: raw.quotedTweet.text,
          authorName: raw.quotedTweet.author.name,
          authorHandle: raw.quotedTweet.author.screenName,
          authorVerified: false,
          likes: 0,
          retweets: 0,
          replies: 0,
          views: 0,
          createdAt: '',
          isRetweet: false,
          score: 0,
        }
      : undefined,
    score: raw.score,
  }
}

function mapUserProfile(raw: RawUserProfile): UserProfile {
  return {
    id: raw.id,
    name: raw.name,
    screenName: raw.screenName,
    bio: raw.bio,
    location: raw.location,
    url: raw.url,
    followersCount: raw.followers,
    followingCount: raw.following,
    tweetsCount: raw.tweets,
    likesCount: raw.likes,
    verified: raw.verified,
    profileImageUrl: raw.profileImageUrl,
    createdAt: raw.createdAt,
  }
}

// --- Public fetch functions ---

export interface FetchResult<T> {
  success: boolean
  data: T
  error?: string
  stderr?: string
  cursor?: string | null
}

export async function fetchFeed(
  type: 'for_you' | 'following',
  max?: number,
  cursor?: string
): Promise<FetchResult<Tweet[]>> {
  const args = ['feed', '--json', '--type', type === 'for_you' ? 'for-you' : 'following']
  if (max) args.push('--max', String(max))
  if (cursor) args.push('--cursor', cursor)

  const result = await exec(args)

  if (result.exitCode !== 0) {
    return {
      success: false,
      data: [],
      error: extractError(result.stderr),
      stderr: result.stderr,
    }
  }

  try {
    const parsed: PaginatedTweetsResponse = JSON.parse(result.stdout)
    return { success: true, data: parsed.tweets.map(mapTweet), cursor: parsed.cursor }
  } catch (e: unknown) {
    const detail = e instanceof Error ? e.message : String(e)
    return { success: false, data: [], error: `Failed to parse tweet JSON: ${detail}` }
  }
}

export async function fetchBookmarks(max?: number, cursor?: string): Promise<FetchResult<Tweet[]>> {
  const args = ['favorites', '--json']
  if (max) args.push('--max', String(max))
  if (cursor) args.push('--cursor', cursor)

  const result = await exec(args)

  if (result.exitCode !== 0) {
    return { success: false, data: [], error: extractError(result.stderr) }
  }

  try {
    const parsed: PaginatedTweetsResponse = JSON.parse(result.stdout)
    return { success: true, data: parsed.tweets.map(mapTweet), cursor: parsed.cursor }
  } catch (e: unknown) {
    const detail = e instanceof Error ? e.message : String(e)
    return { success: false, data: [], error: `Failed to parse tweet JSON: ${detail}` }
  }
}

export async function fetchSearch(
  query: string,
  type?: string,
  max?: number,
  cursor?: string
): Promise<FetchResult<Tweet[]>> {
  const args = ['search', query, '--json']
  if (type) args.push('--type', type)
  if (max) args.push('--max', String(max))
  if (cursor) args.push('--cursor', cursor)

  const result = await exec(args)

  if (result.exitCode !== 0) {
    return { success: false, data: [], error: extractError(result.stderr) }
  }

  try {
    const parsed: PaginatedTweetsResponse = JSON.parse(result.stdout)
    return { success: true, data: parsed.tweets.map(mapTweet), cursor: parsed.cursor }
  } catch (e: unknown) {
    const detail = e instanceof Error ? e.message : String(e)
    return { success: false, data: [], error: `Failed to parse tweet JSON: ${detail}` }
  }
}

export async function fetchTweetDetail(
  tweetId: string,
  max?: number
): Promise<FetchResult<Tweet[]>> {
  const args = ['tweet', tweetId, '--json']
  if (max) args.push('--max', String(max))

  const result = await exec(args)

  if (result.exitCode !== 0) {
    return { success: false, data: [], error: extractError(result.stderr) }
  }

  try {
    const parsed: PaginatedTweetsResponse = JSON.parse(result.stdout)
    return { success: true, data: parsed.tweets.map(mapTweet), cursor: parsed.cursor }
  } catch (e: unknown) {
    const detail = e instanceof Error ? e.message : String(e)
    return { success: false, data: [], error: `Failed to parse tweet JSON: ${detail}` }
  }
}

export async function fetchUserPosts(
  screenName: string,
  max?: number,
  cursor?: string
): Promise<FetchResult<Tweet[]>> {
  const args = ['user-posts', screenName, '--json']
  if (max) args.push('--max', String(max))
  if (cursor) args.push('--cursor', cursor)

  const result = await exec(args)

  if (result.exitCode !== 0) {
    return { success: false, data: [], error: extractError(result.stderr) }
  }

  try {
    const parsed: PaginatedTweetsResponse = JSON.parse(result.stdout)
    return { success: true, data: parsed.tweets.map(mapTweet), cursor: parsed.cursor }
  } catch (e: unknown) {
    const detail = e instanceof Error ? e.message : String(e)
    return { success: false, data: [], error: `Failed to parse tweet JSON: ${detail}` }
  }
}

export async function fetchUserLikes(
  screenName: string,
  max?: number,
  cursor?: string
): Promise<FetchResult<Tweet[]>> {
  const args = ['likes', screenName, '--json']
  if (max) args.push('--max', String(max))
  if (cursor) args.push('--cursor', cursor)

  const result = await exec(args)

  if (result.exitCode !== 0) {
    return { success: false, data: [], error: extractError(result.stderr) }
  }

  try {
    const parsed: PaginatedTweetsResponse = JSON.parse(result.stdout)
    return { success: true, data: parsed.tweets.map(mapTweet), cursor: parsed.cursor }
  } catch (e: unknown) {
    const detail = e instanceof Error ? e.message : String(e)
    return { success: false, data: [], error: `Failed to parse tweet JSON: ${detail}` }
  }
}

export async function fetchFollowers(
  screenName: string,
  max?: number,
  cursor?: string
): Promise<FetchResult<UserProfile[]>> {
  const args = ['followers', screenName, '--json']
  if (max) args.push('--max', String(max))
  if (cursor) args.push('--cursor', cursor)

  const result = await exec(args)

  if (result.exitCode !== 0) {
    return { success: false, data: [], error: extractError(result.stderr) }
  }

  try {
    const parsed: PaginatedUsersResponse = JSON.parse(result.stdout)
    return { success: true, data: parsed.users.map(mapUserProfile), cursor: parsed.cursor }
  } catch (e: unknown) {
    const detail = e instanceof Error ? e.message : String(e)
    return { success: false, data: [], error: `Failed to parse user JSON: ${detail}` }
  }
}

export async function fetchFollowing(
  screenName: string,
  max?: number,
  cursor?: string
): Promise<FetchResult<UserProfile[]>> {
  const args = ['following', screenName, '--json']
  if (max) args.push('--max', String(max))
  if (cursor) args.push('--cursor', cursor)

  const result = await exec(args)

  if (result.exitCode !== 0) {
    return { success: false, data: [], error: extractError(result.stderr) }
  }

  try {
    const parsed: PaginatedUsersResponse = JSON.parse(result.stdout)
    return { success: true, data: parsed.users.map(mapUserProfile), cursor: parsed.cursor }
  } catch (e: unknown) {
    const detail = e instanceof Error ? e.message : String(e)
    return { success: false, data: [], error: `Failed to parse user JSON: ${detail}` }
  }
}

export async function fetchUser(screenName: string): Promise<FetchResult<UserProfile | null>> {
  const args = ['user', screenName, '--json']

  const result = await exec(args)

  if (result.exitCode !== 0) {
    return { success: false, data: null, error: extractError(result.stderr) }
  }

  try {
    const raw: RawUserProfile = JSON.parse(result.stdout)
    return { success: true, data: mapUserProfile(raw) }
  } catch (e: unknown) {
    const detail = e instanceof Error ? e.message : String(e)
    return { success: false, data: null, error: `Failed to parse user JSON: ${detail}` }
  }
}

// --- Write actions (fire and forget, return success/error) ---

export async function postTweet(text: string, replyTo?: string): Promise<FetchResult<null>> {
  const args = ['post', text]
  if (replyTo) args.push('--reply-to', replyTo)

  const result = await exec(args)

  if (result.exitCode !== 0) {
    return { success: false, data: null, error: extractError(result.stderr) }
  }
  return { success: true, data: null }
}

export async function likeTweet(tweetId: string): Promise<FetchResult<null>> {
  const result = await exec(['like', tweetId])
  if (result.exitCode !== 0) {
    return { success: false, data: null, error: extractError(result.stderr) }
  }
  return { success: true, data: null }
}

export async function unlikeTweet(tweetId: string): Promise<FetchResult<null>> {
  const result = await exec(['unlike', tweetId])
  if (result.exitCode !== 0) {
    return { success: false, data: null, error: extractError(result.stderr) }
  }
  return { success: true, data: null }
}

export async function retweet(tweetId: string): Promise<FetchResult<null>> {
  const result = await exec(['rt', tweetId])
  if (result.exitCode !== 0) {
    return { success: false, data: null, error: extractError(result.stderr) }
  }
  return { success: true, data: null }
}

export async function unretweet(tweetId: string): Promise<FetchResult<null>> {
  const result = await exec(['unrt', tweetId])
  if (result.exitCode !== 0) {
    return { success: false, data: null, error: extractError(result.stderr) }
  }
  return { success: true, data: null }
}

export async function bookmarkTweet(tweetId: string): Promise<FetchResult<null>> {
  const result = await exec(['favorite', tweetId])
  if (result.exitCode !== 0) {
    return { success: false, data: null, error: extractError(result.stderr) }
  }
  return { success: true, data: null }
}

export async function unbookmarkTweet(tweetId: string): Promise<FetchResult<null>> {
  const result = await exec(['unfavorite', tweetId])
  if (result.exitCode !== 0) {
    return { success: false, data: null, error: extractError(result.stderr) }
  }
  return { success: true, data: null }
}

export async function deleteTweet(tweetId: string): Promise<FetchResult<null>> {
  const result = await exec(['delete', tweetId])
  if (result.exitCode !== 0) {
    return { success: false, data: null, error: extractError(result.stderr) }
  }
  return { success: true, data: null }
}

// --- Helpers ---

function extractError(stderr: string): string {
  // Extract the first "Error: ..." line from stderr
  const lines = stderr.split('\n')
  for (const line of lines) {
    if (line.startsWith('Error:')) {
      return line.replace('Error: ', '')
    }
  }
  return stderr.trim() || 'Unknown error'
}
