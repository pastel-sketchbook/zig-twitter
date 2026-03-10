import { Show } from 'solid-js'
import type { AppState } from '../state'
import { formatCount } from '../utils'

interface UserProfileViewProps {
  state: AppState
}

export function UserProfileView(props: UserProfileViewProps) {
  const { state } = props
  const theme = () => state.theme()
  const user = () => state.userProfile()

  return (
    <Show when={state.view() === 'user' && user()}>
      <box
        flexDirection="column"
        width="100%"
        flexGrow={1}
        backgroundColor={theme().contentPanelBg}
        paddingLeft={2}
        paddingRight={2}
        paddingTop={1}
      >
        {/* Name and handle */}
        <box flexDirection="row" gap={1}>
          <text fg={theme().responseFg}>
            <strong>{user()?.name}</strong>
          </text>
          <text fg={theme().mutedFg}>@{user()?.screenName}</text>
          <Show when={user()?.verified}>
            <text fg={theme().actionColor}> verified</text>
          </Show>
        </box>

        {/* Bio */}
        <Show when={user()?.bio}>
          <box paddingTop={1} width="100%">
            <text fg={theme().responseFg}>{user()?.bio}</text>
          </box>
        </Show>

        {/* Location and URL */}
        <box flexDirection="row" paddingTop={1} gap={3}>
          <Show when={user()?.location}>
            <text fg={theme().mutedFg}>{user()?.location}</text>
          </Show>
          <Show when={user()?.url}>
            <text fg={theme().actionColor}>{user()?.url}</text>
          </Show>
        </box>

        {/* Joined date */}
        <Show when={user()?.createdAt}>
          <box paddingTop={0}>
            <text fg={theme().mutedFg}>Joined {user()?.createdAt}</text>
          </box>
        </Show>

        {/* Stats */}
        <box flexDirection="row" paddingTop={1} gap={3}>
          <text fg={theme().responseFg}>
            <strong>{formatCount(user()?.followersCount)}</strong>{' '}
            <text fg={theme().mutedFg}>followers</text>
          </text>
          <text fg={theme().responseFg}>
            <strong>{formatCount(user()?.followingCount)}</strong>{' '}
            <text fg={theme().mutedFg}>following</text>
          </text>
          <text fg={theme().responseFg}>
            <strong>{formatCount(user()?.tweetsCount)}</strong>{' '}
            <text fg={theme().mutedFg}>tweets</text>
          </text>
          <text fg={theme().responseFg}>
            <strong>{formatCount(user()?.likesCount)}</strong>{' '}
            <text fg={theme().mutedFg}>likes</text>
          </text>
        </box>

        {/* Link */}
        <box paddingTop={1}>
          <text fg={theme().mutedFg}>x.com/{user()?.screenName}</text>
        </box>
      </box>
    </Show>
  )
}
