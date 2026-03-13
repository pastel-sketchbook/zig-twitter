/// Status bar message formatters for each view.

function moreHint(hasMore: boolean): string {
  return hasMore ? ', m more' : ''
}

export function feedStatus(count: number, hasMore = false): string {
  return `${count} tweet${count === 1 ? '' : 's'} — ↑/↓ navigate, Tab pane, r replies, Enter detail, f feed type, B bookmarks, R refresh${moreHint(hasMore)}, T theme, q quit`
}

export function bookmarkStatus(count: number, hasMore = false): string {
  return `${count} bookmark${count === 1 ? '' : 's'} — ↑/↓ navigate, Enter detail, Esc back to feed${moreHint(hasMore)}, T theme, q quit`
}

export function searchStatus(count: number, query: string, hasMore = false): string {
  return `${count} result${count === 1 ? '' : 's'} for "${query}" — ↑/↓ navigate, Enter detail, Esc back${moreHint(hasMore)}, q quit`
}

export function userPostsStatus(count: number, screenName: string, hasMore = false): string {
  return `${count} post${count === 1 ? '' : 's'} by @${screenName} — ↑/↓ navigate, Enter detail, Esc back${moreHint(hasMore)}, q quit`
}

export function detailStatus(): string {
  return 'Tweet detail — Esc back, o media, u author, Q quoted, l like, L unlike, r RT, R unRT, b bookmark, B unbookmark, q quit'
}

export function userStatus(name: string): string {
  return `@${name} — Esc back, p view posts, q quit`
}
