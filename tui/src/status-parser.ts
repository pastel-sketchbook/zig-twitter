// Pure parsing logic for status bar badge rendering.

export interface BadgeColor {
  bg: string
  fg: string
}

export interface BadgePalette {
  navigation: BadgeColor
  action: BadgeColor
  modify: BadgeColor
  danger: BadgeColor
  quit: BadgeColor
  info: BadgeColor
  filter: BadgeColor
}

export type BadgeCategory = keyof BadgePalette

export interface Segment {
  text: string
  badge: BadgeColor | null
}

export function classifyShortcut(text: string): BadgeCategory {
  const t = text.toLowerCase()
  if (t.includes('quit')) return 'quit'
  if (t.includes('del')) return 'danger'
  if (
    t.includes('navigate') ||
    t.includes('nav') ||
    t.includes('enter') ||
    t.includes('esc') ||
    t.includes('tabs') ||
    t.includes('↑') ||
    t.includes('↓')
  )
    return 'navigation'
  if (
    t.includes('create') ||
    t.includes('add') ||
    t.includes('post') ||
    t.includes('like') ||
    t.includes('retweet') ||
    t.includes('bookmark') ||
    t.includes('search') ||
    t.includes('refresh') ||
    t.includes('open') ||
    t.includes('retry')
  )
    return 'action'
  if (
    t.includes('rename') ||
    t.includes('context') ||
    t.includes('edit') ||
    t.includes('view') ||
    t.includes('save') ||
    t.includes('reply') ||
    t.includes('detail')
  )
    return 'modify'
  if (t.includes('filter') || t.includes('cycle') || t.includes('theme')) return 'filter'
  if (t.includes('tab') || t.includes('select') || t.includes('type') || t.includes('feed'))
    return 'info'
  return 'info'
}

// Detect if a comma-separated chunk looks like a shortcut hint.
const SHORTCUT_STARTS = new Set(['enter', 'esc', 'tab', 'press', '↑/↓', '↑', '↓'])

const NON_SHORTCUT_WORDS = new Set([
  'type',
  'edit',
  'no',
  'input',
  'error',
  'delete',
  'select',
  'style',
  'preset',
  'presets',
])

export function isShortcutChunk(chunk: string): boolean {
  const trimmed = chunk.trim()
  if (trimmed.length === 0) return false

  const lowerTrimmed = trimmed.toLowerCase()
  for (const start of SHORTCUT_STARTS) {
    if (lowerTrimmed.startsWith(start)) return true
  }

  // Tab number pattern: "1/2/3 tabs"
  if (/^[0-9]\/[0-9]\/[0-9]/.test(trimmed)) return true

  // Single-letter key commands: "c create", "D del", "q quit", "o open"
  if (/^[a-zA-Z] [a-z]/.test(trimmed)) {
    const word = trimmed.split(' ')[0].toLowerCase()
    if (!NON_SHORTCUT_WORDS.has(word)) return true
  }

  if (/^[a-zA-Z]$/.test(trimmed)) return true

  return false
}

export function parseStatusMessage(status: string, badges: BadgePalette): Segment[] {
  const segments: Segment[] = []

  const dashParts = status.split(' — ')

  if (dashParts.length >= 2) {
    let shortcutPartIdx = -1
    for (let i = 1; i < dashParts.length; i++) {
      const chunks = dashParts[i].split(', ')
      const shortcutCount = chunks.filter((c) => isShortcutChunk(c)).length
      if (shortcutCount >= chunks.length * 0.5 && shortcutCount >= 2) {
        shortcutPartIdx = i
        break
      }
    }

    if (shortcutPartIdx === -1) {
      shortcutPartIdx = dashParts.length - 1
    }

    const contextParts = dashParts.slice(0, shortcutPartIdx)
    if (contextParts.length > 0) {
      segments.push({ text: `${contextParts.join(' — ')}  `, badge: null })
    }

    const shortcutStr = dashParts.slice(shortcutPartIdx).join(', ')
    const shortcutChunks = shortcutStr.split(', ')
    for (const chunk of shortcutChunks) {
      const category = classifyShortcut(chunk)
      segments.push({ text: ` ${chunk} `, badge: badges[category] })
    }
  } else {
    const chunks = status.split(', ')
    if (chunks.length >= 2) {
      let firstShortcutIdx = -1
      for (let i = 0; i < chunks.length; i++) {
        if (isShortcutChunk(chunks[i].trim())) {
          firstShortcutIdx = i
          break
        }
      }

      if (firstShortcutIdx >= 0) {
        if (firstShortcutIdx > 0) {
          const contextStr = chunks.slice(0, firstShortcutIdx).join(', ')
          segments.push({ text: `${contextStr}  `, badge: null })
        }
        for (let i = firstShortcutIdx; i < chunks.length; i++) {
          const category = classifyShortcut(chunks[i])
          segments.push({ text: ` ${chunks[i].trim()} `, badge: badges[category] })
        }
      } else {
        segments.push({ text: status, badge: null })
      }
    } else {
      if (isShortcutChunk(status)) {
        const category = classifyShortcut(status)
        segments.push({ text: ` ${status.trim()} `, badge: badges[category] })
      } else {
        segments.push({ text: status, badge: null })
      }
    }
  }

  return segments
}
