import type { ScrollBoxRenderable } from '@opentui/core'
import { createEffect, For, Show } from 'solid-js'
import type { AppState, Tweet } from '../state'
import { formatCount } from '../utils'

interface TweetListViewProps {
  state: AppState
}

function TweetRow(props: { tweet: Tweet; idx: number; selected: boolean; state: AppState }) {
  const theme = () => props.state.theme()
  const isSelected = () => props.selected
  const isEven = () => props.idx % 2 === 0

  const rowBg = () => {
    if (isSelected()) return theme().selectedBg
    return isEven() ? theme().zebraEvenBg : theme().zebraOddBg
  }

  const textFg = () => (isSelected() ? theme().selectedFg : theme().responseFg)
  const mutedFg = () => (isSelected() ? theme().selectedFg : theme().mutedFg)

  return (
    <box
      flexDirection="column"
      width="100%"
      backgroundColor={rowBg()}
      paddingLeft={2}
      paddingRight={2}
    >
      {/* Author line */}
      <box flexDirection="row" width="100%" gap={1}>
        <text fg={textFg()}>
          {isSelected() ? '> ' : '  '}
          <strong>{props.tweet.authorName}</strong>
        </text>
        <text fg={mutedFg()}>@{props.tweet.authorHandle}</text>
        <Show when={props.tweet.isRetweet && props.tweet.retweetedBy}>
          <text fg={mutedFg()}> RT @{props.tweet.retweetedBy}</text>
        </Show>
      </box>
      {/* Tweet text (truncated to one line) */}
      <box width="100%">
        <text fg={textFg()} flexShrink={1}>
          {'  '}
          {props.tweet.text.split('\n')[0]?.slice(0, 120) ?? ''}
        </text>
      </box>
      {/* Metrics line */}
      <box flexDirection="row" width="100%" gap={2} paddingBottom={0}>
        <text fg={mutedFg()}>
          {'  '}
          {props.tweet.media.some((m) => m.type === 'video')
            ? '🎬 '
            : props.tweet.media.some((m) => m.type === 'photo')
              ? '📷 '
              : ''}
          {props.tweet.urls.some((u) => u.includes('youtube.com') || u.includes('youtu.be'))
            ? '▶️ '
            : ''}
          {formatCount(props.tweet.likes)} likes {formatCount(props.tweet.retweets)} RT{' '}
          {formatCount(props.tweet.replies)} replies {formatCount(props.tweet.views)} views
        </text>
      </box>
    </box>
  )
}

export function TweetListView(props: TweetListViewProps) {
  const { state } = props
  const theme = () => state.theme()

  let scrollboxRef: ScrollBoxRenderable | undefined

  // Sync scroll position from state to scrollbox element
  createEffect(() => {
    const scrollTop = state.listScrollTop()
    if (scrollboxRef) {
      scrollboxRef.scrollTop = scrollTop
    }
  })

  return (
    <box flexDirection="column" width="100%" flexGrow={1} backgroundColor={theme().responseBg}>
      <Show when={state.loading()}>
        <box paddingLeft={2} paddingTop={1}>
          <text fg={theme().mutedFg}>Loading tweets...</text>
        </box>
      </Show>
      <Show when={state.error() !== ''}>
        <box paddingLeft={2} paddingTop={1}>
          <text fg={theme().dangerColor}>{state.error()}</text>
        </box>
      </Show>
      <Show when={!state.loading() && state.error() === '' && state.tweets().length === 0}>
        <box paddingLeft={2} paddingTop={1}>
          <text fg={theme().mutedFg}>No tweets to display</text>
        </box>
      </Show>
      <Show when={!state.loading() && state.tweets().length > 0}>
        <scrollbox
          height="100%"
          scrollY={true}
          verticalScrollbarOptions={{ visible: false }}
          ref={(el: ScrollBoxRenderable) => {
            scrollboxRef = el
          }}
        >
          <box flexDirection="column" width="100%">
            <For each={state.tweets()}>
              {(tweet, idx) => (
                <TweetRow
                  tweet={tweet}
                  idx={idx()}
                  selected={idx() === state.selectedTweetIdx()}
                  state={state}
                />
              )}
            </For>
          </box>
        </scrollbox>
      </Show>
    </box>
  )
}
