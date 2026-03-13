/// Kitty graphics protocol support for inline image display.
/// Ghostty and Kitty terminals support this protocol.
///
/// Based on the working implementation from yp (Rust):
/// - Uses direct data transmission (t=d) with chunked base64 encoding
/// - Images sent at full resolution; terminal scales via c/r parameters
/// - Atomic replacement via fixed image ID (i=1) and placement ID (p=1)
/// - Synchronized output wrapping prevents flicker
/// - All images converted to PNG before sending (kitty protocol requires f=100 = PNG)

import { existsSync, openSync, unlinkSync, writeSync } from 'node:fs'

const ESC = '\x1b'
const ST = `${ESC}\\`
const IMAGE_ID = 1
const PLACEMENT_ID = 1
const CHUNK_SIZE = 4096

// Open /dev/tty for direct terminal writes — bypasses OpenTUI's stdout entirely.
// This prevents kitty protocol data from interleaving with TUI rendering output.
let ttyFd: number | null = null
try {
  ttyFd = openSync('/dev/tty', 'w')
} catch {
  /* /dev/tty unavailable — fall back to process.stdout */
}

function writeTty(data: string): void {
  if (ttyFd !== null) {
    writeSync(ttyFd, data)
  } else {
    process.stdout.write(data)
  }
}

/**
 * Detect if the terminal supports the kitty graphics protocol.
 * Checks TERM_PROGRAM and TERM environment variables for known-compatible terminals.
 */
export function supportsKittyGraphics(): boolean {
  const termProgram = (process.env.TERM_PROGRAM ?? '').toLowerCase()
  const term = (process.env.TERM ?? '').toLowerCase()
  return (
    termProgram === 'ghostty' ||
    termProgram === 'kitty' ||
    termProgram === 'wezterm' ||
    term === 'xterm-kitty' ||
    term === 'xterm-ghostty' ||
    term === 'ghostty' ||
    term.includes('ghostty') ||
    term.includes('kitty')
  )
}

/**
 * Check if a Buffer contains PNG data by inspecting the magic bytes.
 */
function isPng(data: Buffer): boolean {
  return (
    data.length >= 4 && data[0] === 0x89 && data[1] === 0x50 && data[2] === 0x4e && data[3] === 0x47
  )
}

/**
 * Convert image data to PNG (and optionally resize) using macOS `sips` command.
 * When maxWidth/maxHeight are provided, the image is resized to fit within
 * that box while preserving aspect ratio. This dramatically reduces PNG size
 * and the number of kitty protocol chunks needed.
 * Returns the PNG buffer, or null if conversion fails.
 */
async function convertToPng(
  data: Buffer,
  maxWidth?: number,
  maxHeight?: number
): Promise<Buffer | null> {
  const ts = Date.now()
  const tmpIn = `/tmp/zt-img-${ts}.dat`
  const tmpOut = `/tmp/zt-img-${ts}.png`
  try {
    await Bun.write(tmpIn, data)

    // Step 1: convert to PNG
    const conv = Bun.spawnSync({
      cmd: ['sips', '-s', 'format', 'png', tmpIn, '--out', tmpOut],
      stdio: ['ignore', 'ignore', 'ignore'],
    })
    if (conv.exitCode !== 0) return null

    // Step 2: resize in-place if dimensions provided
    if (maxWidth && maxHeight) {
      const resize = Bun.spawnSync({
        cmd: ['sips', '--resampleHeightWidthMax', String(Math.max(maxWidth, maxHeight)), tmpOut],
        stdio: ['ignore', 'ignore', 'ignore'],
      })
      if (resize.exitCode !== 0) {
        /* resize failed — use unconverted PNG */
      }
    }

    const pngFile = Bun.file(tmpOut)
    const ab = await pngFile.arrayBuffer()
    return Buffer.from(ab)
  } catch {
    return null
  } finally {
    try {
      if (existsSync(tmpIn)) unlinkSync(tmpIn)
    } catch {
      /* ignore */
    }
    try {
      if (existsSync(tmpOut)) unlinkSync(tmpOut)
    } catch {
      /* ignore */
    }
  }
}

/**
 * Fetch an image URL and return PNG data ready for kitty protocol.
 * Automatically converts non-PNG images (JPEG, GIF, WebP) to PNG using sips.
 * When maxWidth/maxHeight are provided, the image is resized to fit within
 * that pixel box (reduces data from ~900KB to ~50-100KB for typical tweets).
 */
export async function fetchImage(
  url: string,
  signal?: AbortSignal,
  maxWidth?: number,
  maxHeight?: number
): Promise<Buffer | null> {
  try {
    const resp = await fetch(url, { redirect: 'follow', signal })
    if (!resp.ok) return null
    const ab = await resp.arrayBuffer()
    let buf = Buffer.from(ab)

    // Always go through convertToPng when we need to resize, even if already PNG
    if (!isPng(buf) || (maxWidth && maxHeight)) {
      const converted = await convertToPng(buf, maxWidth, maxHeight)
      if (!converted) return null
      buf = converted
    }

    return buf
  } catch {
    return null
  }
}

/**
 * Write a kitty graphics protocol image using direct data transmission (t=d).
 * The image data MUST be PNG (use fetchImage which handles conversion).
 * Base64-encoded and sent in 4096-byte chunks.
 * Uses synchronized output wrapping to prevent flicker.
 *
 * Using fixed i=1, p=1 means re-sending atomically replaces the previous
 * image without needing to delete first (no visible gap).
 */
export function writeKittyImage(
  imageData: Buffer,
  row: number,
  col: number,
  cols: number,
  rows: number
): void {
  const b64 = imageData.toString('base64')
  const chunks: string[] = []
  for (let i = 0; i < b64.length; i += CHUNK_SIZE) {
    chunks.push(b64.slice(i, i + CHUNK_SIZE))
  }
  if (chunks.length === 0) return

  let output = ''

  // Begin synchronized update — terminal buffers until end marker
  output += `${ESC}[?2026h`

  // Position cursor at the target cell (1-indexed)
  output += `${ESC}[${row};${col}H`

  for (let i = 0; i < chunks.length; i++) {
    const more = i < chunks.length - 1 ? 1 : 0

    if (i === 0) {
      // First chunk: full header with all parameters
      output += `${ESC}_Ga=T,f=100,t=d,i=${IMAGE_ID},p=${PLACEMENT_ID},c=${cols},r=${rows},q=2,m=${more};${chunks[i]}${ST}`
    } else {
      // Continuation chunks: only m= flag + data
      output += `${ESC}_Gm=${more};${chunks[i]}${ST}`
    }
  }

  // End synchronized update — terminal renders the complete frame
  output += `${ESC}[?2026l`

  writeTty(output)
}

/**
 * Delete the image placement with i=1 (targeted cleanup).
 * Use this when leaving the viewer or clearing the image area.
 */
export function clearKittyImage(): void {
  writeTty(`${ESC}_Ga=d,d=i,i=${IMAGE_ID},q=2${ST}`)
}

/**
 * Delete all kitty images (used on app exit).
 */
export function clearAllKittyImages(): void {
  writeTty(`${ESC}_Ga=d,d=a,q=2${ST}`)
}
