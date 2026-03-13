import type { ScrollBoxRenderable } from '@opentui/core'
import { createEffect, For, Show } from 'solid-js'
import type { AppState } from '../state'
import { formatCount } from '../utils'

interface TweetDetailViewProps {
  state: AppState
}

export function TweetDetailView(props: TweetDetailViewProps) {
  const { state } = props
  const theme = () => state.theme()
  const tweet = () => state.selectedTweet() ?? state.tweets()[state.selectedTweetIdx()] ?? null

  let scrollboxRef: ScrollBoxRenderable | undefined

  // Sync scroll position from state to scrollbox element
  createEffect(() => {
    const scrollTop = state.detailScrollTop()
    if (scrollboxRef) {
      scrollboxRef.scrollTop = scrollTop
    }
  })

  return (
    <Show when={state.view() !== 'user' && tweet()}>
      <scrollbox
        scrollY={true}
        verticalScrollbarOptions={{ visible: false }}
        width="100%"
        flexGrow={1}
        backgroundColor={theme().contentPanelBg}
        ref={(el: ScrollBoxRenderable) => {
          scrollboxRef = el
        }}
      >
        <box flexDirection="column" width="100%" paddingLeft={2} paddingRight={2} paddingTop={1}>
          {/* Author info */}
          <box flexDirection="row" gap={1}>
            <text fg={theme().responseFg}>
              <strong>{tweet()?.authorName}</strong>
            </text>
            <text fg={theme().mutedFg}>@{tweet()?.authorHandle}</text>
            <Show when={tweet()?.authorVerified}>
              <text fg={theme().actionColor}> verified</text>
            </Show>
          </box>

          {/* Timestamp */}
          <box paddingTop={0}>
            <text fg={theme().mutedFg}>{tweet()?.createdAt}</text>
          </box>

          {/* Tweet text */}
          <box paddingTop={1} width="100%">
            <text fg={theme().responseFg}>{tweet()?.text}</text>
          </box>

          {/* Media attachments */}
          <Show when={tweet()?.media && tweet()?.media.length > 0}>
            <box flexDirection="column" paddingTop={1}>
              <For each={tweet()?.media ?? []}>
                {(media) => (
                  <text fg={theme().actionColor}>
                    {media.type === 'photo' ? '📷' : media.type === 'video' ? '🎬' : '🔄'}{' '}
                    {media.url}
                    {media.width && media.height ? ` (${media.width}×${media.height})` : ''}
                  </text>
                )}
              </For>
            </box>
          </Show>

          {/* URLs (highlight YouTube) */}
          <Show when={tweet()?.urls && tweet()?.urls.length > 0}>
            <box flexDirection="column" paddingTop={1}>
              <For each={tweet()?.urls ?? []}>
                {(url) => (
                  <text
                    fg={
                      url.includes('youtube.com') || url.includes('youtu.be')
                        ? theme().actionColor
                        : theme().mutedFg
                    }
                  >
                    {url.includes('youtube.com') || url.includes('youtu.be') ? '▶️' : '🔗'} {url}
                  </text>
                )}
              </For>
            </box>
          </Show>

          {/* Quoted tweet */}
          <Show when={tweet()?.quotedTweet}>
            <box
              flexDirection="column"
              paddingTop={1}
              paddingLeft={2}
              width="100%"
              borderStyle="rounded"
              borderColor={theme().primaryBorder}
            >
              <box flexDirection="row" gap={1}>
                <text fg={theme().responseFg}>
                  <strong>{tweet()?.quotedTweet?.authorName}</strong>
                </text>
                <text fg={theme().mutedFg}>@{tweet()?.quotedTweet?.authorHandle}</text>
              </box>
              <text fg={theme().responseFg}>{tweet()?.quotedTweet?.text}</text>
              <text fg={theme().mutedFg}>
                {formatCount(tweet()?.quotedTweet?.likes)} likes{' '}
                {formatCount(tweet()?.quotedTweet?.retweets)} RT{' '}
                {formatCount(tweet()?.quotedTweet?.replies)} replies{' '}
                {formatCount(tweet()?.quotedTweet?.views)} views
              </text>
            </box>
          </Show>

          {/* Metrics */}
          <box flexDirection="row" paddingTop={1} gap={3}>
            <text fg={theme().actionColor}>
              <strong>{formatCount(tweet()?.likes)}</strong> likes
            </text>
            <text fg={theme().modifyColor}>
              <strong>{formatCount(tweet()?.retweets)}</strong> retweets
            </text>
            <text fg={theme().mutedFg}>
              <strong>{formatCount(tweet()?.replies)}</strong> replies
            </text>
            <text fg={theme().mutedFg}>
              <strong>{formatCount(tweet()?.views)}</strong> views
            </text>
          </box>

          {/* Retweet info */}
          <Show when={tweet()?.isRetweet && tweet()?.retweetedBy}>
            <box paddingTop={1}>
              <text fg={theme().sharedBadgeFg}>Retweeted by @{tweet()?.retweetedBy}</text>
            </box>
          </Show>

          {/* Replies (lazy-loaded with r key) */}
          <Show when={state.detailReplies().length > 0}>
            <box flexDirection="column" paddingTop={1}>
              <text fg={theme().mutedFg}>
                <strong>— {state.detailReplies().length} replies —</strong>
              </text>
              <For each={state.detailReplies()}>
                {(reply) => (
                  <box flexDirection="column" paddingTop={1} paddingLeft={1}>
                    <box flexDirection="row" gap={1}>
                      <text fg={theme().responseFg}>
                        <strong>{reply.authorName}</strong>
                      </text>
                      <text fg={theme().mutedFg}>@{reply.authorHandle}</text>
                    </box>
                    <text fg={theme().responseFg}>{reply.text}</text>
                    <text fg={theme().mutedFg}>
                      {formatCount(reply.likes)} likes {formatCount(reply.retweets)} RT{'  '}
                      {formatCount(reply.replies)} replies
                    </text>
                  </box>
                )}
              </For>
            </box>
          </Show>
        </box>
      </scrollbox>
    </Show>
  )
}
