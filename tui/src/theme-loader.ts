// Theme loader: discovers GPUI JSON theme files, maps them to TUI Theme objects,
// and manages theme preference persistence in ~/.zig-twitter/prefs.json.

import { mkdir, readdir } from 'node:fs/promises'
import { join, resolve } from 'node:path'
import type { BadgePalette } from './status-parser'
import type { Theme } from './theme'
import { darkTheme, detectTheme, lightTheme } from './theme'

// --- GPUI JSON types ---

interface GpuiColors {
  [key: string]: string | undefined
}

interface GpuiThemeVariant {
  name: string
  mode: 'light' | 'dark'
  colors: GpuiColors
}

interface GpuiThemeFile {
  name: string
  themes: GpuiThemeVariant[]
}

// --- Named theme entry ---

export interface NamedTheme {
  name: string
  theme: Theme
}

// --- Color utilities ---

function stripAlpha(hex: string): string {
  if (hex.length === 9 && hex.startsWith('#')) {
    return hex.slice(0, 7)
  }
  return hex
}

function pick(colors: GpuiColors, keys: string[], fallback: string): string {
  for (const key of keys) {
    const val = colors[key]
    if (val !== undefined) return stripAlpha(val)
  }
  return fallback
}

// --- Badge derivation ---

function deriveBadges(colors: GpuiColors, mode: 'light' | 'dark'): BadgePalette {
  const red = pick(colors, ['base.red'], '#bf616a')
  const green = pick(colors, ['base.green'], '#a3be8c')
  const yellow = pick(colors, ['base.yellow'], '#ebcb8b')
  const blue = pick(colors, ['base.blue'], '#88c0d0')
  const magenta = pick(colors, ['base.magenta'], '#b48ead')
  const cyan = pick(colors, ['base.cyan'], '#8fbcbb')

  if (mode === 'dark') {
    const darkFg = '#1a1a2e'
    return {
      navigation: { bg: blue, fg: darkFg },
      action: { bg: green, fg: darkFg },
      modify: { bg: yellow, fg: darkFg },
      danger: { bg: red, fg: darkFg },
      quit: { bg: magenta, fg: darkFg },
      info: { bg: cyan, fg: darkFg },
      filter: { bg: yellow, fg: darkFg },
    }
  }
  const lightFg = '#ffffff'
  return {
    navigation: { bg: blue, fg: lightFg },
    action: { bg: green, fg: lightFg },
    modify: { bg: yellow, fg: lightFg },
    danger: { bg: red, fg: lightFg },
    quit: { bg: magenta, fg: lightFg },
    info: { bg: cyan, fg: lightFg },
    filter: { bg: yellow, fg: lightFg },
  }
}

// --- GPUI -> Theme mapper ---

export function mapGpuiToTheme(colors: GpuiColors, mode: 'light' | 'dark'): Theme {
  const bg = pick(colors, ['background'], mode === 'dark' ? '#16181a' : '#f5f6f1')
  const fg = pick(colors, ['foreground'], mode === 'dark' ? '#f5f6f1' : '#2c5e79')

  return {
    bg,
    responseBg: bg,
    responseFg: fg,
    headerBg: pick(colors, ['title_bar.background', 'tab_bar.background', 'accent.background'], bg),
    headerFg: pick(colors, ['tab.active.foreground', 'accent.foreground', 'foreground'], fg),
    statusBg: pick(colors, ['title_bar.background', 'tab_bar.background', 'accent.background'], bg),
    statusFg: pick(colors, ['muted.foreground', 'foreground'], fg),
    mutedFg: pick(colors, ['muted.foreground', 'tab.foreground', 'foreground'], fg),
    selectedBg: pick(
      colors,
      ['list.active.background', 'primary.background', 'accent.background'],
      mode === 'dark' ? '#1a3a3a' : '#d0d8f8'
    ),
    selectedFg: pick(
      colors,
      ['primary.foreground', 'accent.foreground'],
      mode === 'dark' ? '#a7ffeb' : '#1a3560'
    ),
    contentPanelBg: pick(colors, ['panel.background', 'muted.background'], bg),
    zebraEvenBg: pick(colors, ['list.even.background'], bg),
    zebraOddBg: pick(colors, ['muted.background', 'panel.background'], bg),
    primaryBorder: pick(colors, ['border'], mode === 'dark' ? '#88c0d0' : '#0288d1'),
    dangerColor: pick(
      colors,
      ['base.red', 'danger.background'],
      mode === 'dark' ? '#bf616a' : '#d32f2f'
    ),
    actionColor: pick(colors, ['base.green'], mode === 'dark' ? '#a3be8c' : '#388e3c'),
    modifyColor: pick(colors, ['base.yellow'], mode === 'dark' ? '#ebcb8b' : '#f57f17'),
    ownerBadgeFg: pick(
      colors,
      ['base.blue', 'link.foreground'],
      mode === 'dark' ? '#a7ffeb' : '#4db6ac'
    ),
    sharedBadgeFg: pick(colors, ['base.magenta'], mode === 'dark' ? '#ffcc80' : '#ff8a65'),
    badges: deriveBadges(colors, mode),
  }
}

// --- Theme file loading ---

function getThemesDir(): string {
  return resolve(import.meta.dir, '../themes')
}

export async function loadGpuiThemes(): Promise<NamedTheme[]> {
  const themesDir = getThemesDir()
  const results: NamedTheme[] = []

  let files: string[]
  try {
    files = (await readdir(themesDir)).filter((f) => f.endsWith('.json')).sort()
  } catch (_e: unknown) {
    // Theme directory not readable; return empty list
    return results
  }

  for (const file of files) {
    try {
      const parsed: GpuiThemeFile = await Bun.file(join(themesDir, file)).json()
      if (!Array.isArray(parsed.themes)) continue

      for (const variant of parsed.themes) {
        if (!variant.name || !variant.colors || !variant.mode) continue
        results.push({
          name: variant.name,
          theme: mapGpuiToTheme(variant.colors, variant.mode),
        })
      }
    } catch (_e: unknown) {
      // Skip malformed theme files silently
    }
  }

  return results
}

export async function loadAllThemes(): Promise<NamedTheme[]> {
  const builtIn: NamedTheme[] = [
    { name: 'Dark (Default)', theme: darkTheme },
    { name: 'Light (Default)', theme: lightTheme },
  ]
  const gpui = await loadGpuiThemes()
  return [...builtIn, ...gpui]
}

// --- Preferences persistence ---

function getPrefsDir(): string {
  const homeDir = process.env.HOME || process.env.USERPROFILE || ''
  return join(homeDir, '.zig-twitter')
}

function getPrefsPath(): string {
  return join(getPrefsDir(), 'prefs.json')
}

interface Prefs {
  theme?: string
}

export async function loadThemePref(): Promise<string | null> {
  try {
    const path = getPrefsPath()
    const file = Bun.file(path)
    if (!(await file.exists())) return null
    const prefs: Prefs = await file.json()
    return typeof prefs.theme === 'string' ? prefs.theme : null
  } catch (_e: unknown) {
    // Non-readable prefs file; return no preference
    return null
  }
}

export async function saveThemePref(themeName: string): Promise<void> {
  try {
    const dir = getPrefsDir()
    await mkdir(dir, { recursive: true })

    const path = getPrefsPath()
    let prefs: Prefs = {}

    try {
      const file = Bun.file(path)
      if (await file.exists()) {
        prefs = await file.json()
      }
    } catch (_e: unknown) {
      // Start fresh if prefs are corrupt
    }

    prefs.theme = themeName
    await Bun.write(path, `${JSON.stringify(prefs, null, 2)}\n`)
  } catch (_e: unknown) {
    // Non-fatal: theme still works, just won't persist
  }
}

// --- Initial theme resolution ---

function isGhostty(): boolean {
  const term = (process.env.TERM ?? '').toLowerCase()
  const termProgram = (process.env.TERM_PROGRAM ?? '').toLowerCase()
  return (
    term === 'xterm-ghostty' ||
    termProgram.includes('ghostty') ||
    process.env.GHOST_TERMINAL === '1'
  )
}

export async function resolveInitialThemeIdx(allThemes: NamedTheme[]): Promise<number> {
  const savedName = await loadThemePref()

  if (savedName) {
    const idx = allThemes.findIndex((t) => t.name === savedName)
    if (idx >= 0) return idx
  }

  const preferDark = isGhostty()
  const ffeName = preferDark ? 'FFE Dark' : 'FFE Light'
  const ffeIdx = allThemes.findIndex((t) => t.name === ffeName)
  if (ffeIdx >= 0) return ffeIdx

  const detected = detectTheme()
  if (detected === darkTheme) return 0
  return 1
}
