import type { BadgePalette } from './status-parser'

export interface Theme {
  headerFg: string
  headerBg: string
  statusFg: string
  statusBg: string
  mutedFg: string
  responseBg: string
  responseFg: string
  bg: string
  selectedBg: string
  selectedFg: string
  ownerBadgeFg: string
  sharedBadgeFg: string
  contentPanelBg: string
  zebraEvenBg: string
  zebraOddBg: string
  primaryBorder: string
  dangerColor: string
  actionColor: string
  modifyColor: string
  badges: BadgePalette
}

export const darkTheme: Theme = {
  headerFg: '#ffe082',
  headerBg: '#16181a',
  statusFg: '#b0bec5',
  statusBg: '#16181a',
  mutedFg: '#8ba5b8',
  responseBg: '#1a2220',
  responseFg: '#f5f6f1',
  bg: '#16181a',

  selectedBg: '#1a3a3a',
  selectedFg: '#a7ffeb',
  ownerBadgeFg: '#a7ffeb',
  sharedBadgeFg: '#ffcc80',
  contentPanelBg: '#0f1512',
  zebraEvenBg: '#1a2220',
  zebraOddBg: '#243030',

  primaryBorder: '#88c0d0',
  dangerColor: '#bf616a',
  actionColor: '#a3be8c',
  modifyColor: '#ebcb8b',

  badges: {
    navigation: { bg: '#a8c4d8', fg: '#1a2a3a' },
    action: { bg: '#b5d6a7', fg: '#1a2e1a' },
    modify: { bg: '#f0dca0', fg: '#3a3020' },
    danger: { bg: '#e0a0a5', fg: '#3a1a1a' },
    quit: { bg: '#c8a8c8', fg: '#2a1a2e' },
    info: { bg: '#a0d0d8', fg: '#1a2e2e' },
    filter: { bg: '#e0b8a0', fg: '#2e1a1a' },
  },
}

export const lightTheme: Theme = {
  headerFg: '#2c5e79',
  headerBg: '#d4e4f7',
  statusFg: '#8ba5b8',
  statusBg: '#d4e4f7',
  mutedFg: '#a5b5c1',
  responseBg: '#f0f5f2',
  responseFg: '#2c5e79',
  bg: '#f5f6f1',

  selectedBg: '#d0d8f8',
  selectedFg: '#1a3560',
  ownerBadgeFg: '#4db6ac',
  sharedBadgeFg: '#ff8a65',
  contentPanelBg: '#e8ede9',
  zebraEvenBg: '#f0f5f2',
  zebraOddBg: '#c8d8d0',

  primaryBorder: '#0288d1',
  dangerColor: '#d32f2f',
  actionColor: '#388e3c',
  modifyColor: '#f57f17',

  badges: {
    navigation: { bg: '#3b6ea5', fg: '#ffffff' },
    action: { bg: '#2e7d32', fg: '#ffffff' },
    modify: { bg: '#c67f00', fg: '#ffffff' },
    danger: { bg: '#c62828', fg: '#ffffff' },
    quit: { bg: '#7b1fa2', fg: '#ffffff' },
    info: { bg: '#00838f', fg: '#ffffff' },
    filter: { bg: '#d84315', fg: '#ffffff' },
  },
}

export function detectTheme(): Theme {
  const term = (process.env.TERM ?? '').toLowerCase()
  const termProgram = (process.env.TERM_PROGRAM ?? '').toLowerCase()

  if (
    term === 'xterm-ghostty' ||
    termProgram.includes('ghostty') ||
    process.env.GHOST_TERMINAL === '1'
  ) {
    return darkTheme
  }

  return lightTheme
}
