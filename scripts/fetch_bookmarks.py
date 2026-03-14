#!/usr/bin/env python3
"""Fetch bookmarks from Twitter via the zig-twitter CLI binary.

Fetches in pages of 200, saving each page to /tmp/bm_page{N}.json.
Stops after MAX_PAGES or when no more results are returned.

Usage:
    uv run python scripts/fetch_bookmarks.py
    uv run python scripts/fetch_bookmarks.py --pages 10
"""

import argparse
import json
import subprocess
import sys
from pathlib import Path

BINARY = Path(__file__).resolve().parent.parent / "zig-out" / "bin" / "zig-twitter"
PAGE_SIZE = 200
DEFAULT_MAX_PAGES = 5


def fetch_page(cursor: str | None, max_tweets: int) -> dict:
    """Fetch a single page of bookmarks via the CLI binary."""
    cmd = [str(BINARY), "favorites", "--json", "--max", str(max_tweets)]
    if cursor:
        cmd.extend(["--cursor", cursor])

    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        print(f"Error: {result.stderr.strip()}", file=sys.stderr)
        sys.exit(1)

    return json.loads(result.stdout)


def main():
    parser = argparse.ArgumentParser(description="Fetch bookmarks via zig-twitter CLI")
    parser.add_argument(
        "--pages",
        type=int,
        default=DEFAULT_MAX_PAGES,
        help=f"Maximum number of pages to fetch (default: {DEFAULT_MAX_PAGES})",
    )
    args = parser.parse_args()

    if not BINARY.exists():
        print(f"Error: CLI binary not found at {BINARY}", file=sys.stderr)
        print("Run 'zig build' first.", file=sys.stderr)
        sys.exit(1)

    cursor = None
    total = 0
    page = 0

    for page in range(1, args.pages + 1):
        print(f"Fetching page {page}...", end=" ", flush=True)
        data = fetch_page(cursor, PAGE_SIZE)
        tweets = data.get("tweets", [])
        cursor = data.get("cursor")

        out_path = Path(f"/tmp/bm_page{page}.json")
        with open(out_path, "w") as f:
            json.dump(data, f)

        total += len(tweets)
        print(f"{len(tweets)} tweets (total: {total})")

        if not tweets or not cursor:
            print("No more results.")
            break

    print(f"\nDone. {total} tweets across {page} pages saved to /tmp/bm_page*.json")


if __name__ == "__main__":
    main()
