/** Format a number for compact display (e.g., 1500 -> "1.5K", 2000000 -> "2.0M") */
export function formatCount(n: number | undefined): string {
  if (n === undefined || n === null) return '0'
  if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(1)}M`
  if (n >= 1_000) return `${(n / 1_000).toFixed(1)}K`
  return String(n)
}
