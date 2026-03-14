#!/usr/bin/env python3
"""Convert fetched bookmark JSON pages into individual markdown files.

Reads /tmp/bm_page*.json files (produced by fetch_bookmarks.py) and writes
one .md file per tweet into bookmarks/. Maintains bookmarks/converted_ids.json
for deduplication so incremental runs skip already-converted tweets.

Usage:
    uv run python scripts/convert_bookmarks.py
"""

import glob
import json
import re
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

BOOKMARKS_DIR = Path(__file__).resolve().parent.parent / "bookmarks"
TRACKING_FILE = BOOKMARKS_DIR / "converted_ids.json"


def sanitize_filename(s: str) -> str:
    """Remove characters unsafe for filenames."""
    return re.sub(r"[^\w\-]", "_", s)


def format_number(n: int) -> str:
    if n >= 1_000_000:
        return f"{n / 1_000_000:.1f}M"
    elif n >= 1_000:
        return f"{n / 1_000:.1f}K"
    return str(n)


def tweet_to_markdown(t: dict) -> str:
    """Convert a tweet dict to a markdown string."""
    lines: list[str] = []

    author = t.get("author", {})
    name = author.get("name", "Unknown")
    screen = author.get("screenName", "unknown")
    tweet_id = t["id"]

    # Header
    lines.append(f"# @{screen} — {name}")
    lines.append("")

    # Link to original tweet
    tweet_url = f"https://x.com/{screen}/status/{tweet_id}"
    lines.append(f"[Original tweet]({tweet_url})")
    lines.append("")

    # Date
    created = t.get("createdAt", "")
    lines.append(f"**Date:** {created}")
    lines.append("")

    # Retweet attribution
    if t.get("retweetedBy"):
        lines.append(f"> Retweeted by **{t['retweetedBy']}**")
        lines.append("")

    # Tweet text
    lines.append("---")
    lines.append("")
    text = t.get("text", "")
    lines.append(text)
    lines.append("")

    # URLs
    urls = t.get("urls", [])
    if urls:
        lines.append("### Links")
        lines.append("")
        for url in urls:
            lines.append(f"- {url}")
        lines.append("")

    # Media
    media = t.get("media", [])
    if media:
        lines.append("### Media")
        lines.append("")
        for m in media:
            mtype = m.get("type", "unknown")
            murl = m.get("url", "")
            w = m.get("width", "?")
            h = m.get("height", "?")
            if mtype == "photo":
                lines.append(f"![image]({murl})")
            else:
                lines.append(f"- [{mtype} ({w}x{h})]({murl})")
        lines.append("")

    # Quoted tweet
    qt = t.get("quotedTweet")
    if qt:
        qt_author = qt.get("author", {})
        qt_screen = qt_author.get("screenName", "unknown")
        qt_name = qt_author.get("name", "unknown")
        qt_text = qt.get("text", "")
        qt_id = qt.get("id", "")
        qt_url = f"https://x.com/{qt_screen}/status/{qt_id}" if qt_id else ""
        lines.append("### Quoted Tweet")
        lines.append("")
        lines.append(f"> **@{qt_screen}** ({qt_name})")
        lines.append("> ")
        for qline in qt_text.split("\n"):
            lines.append(f"> {qline}")
        if qt_url:
            lines.append(">")
            lines.append(f"> [View quoted tweet]({qt_url})")
        lines.append("")

    # Metrics
    metrics = t.get("metrics", {})
    if metrics:
        lines.append("### Engagement")
        lines.append("")
        parts = []
        for key in ["likes", "retweets", "replies", "quotes", "views", "bookmarks"]:
            val = metrics.get(key, 0)
            if val > 0:
                parts.append(f"**{key.capitalize()}:** {format_number(val)}")
        lines.append(" | ".join(parts))
        lines.append("")

    # Language
    lang = t.get("lang", "")
    if lang and lang != "en":
        lines.append(f"*Language: {lang}*")
        lines.append("")

    return "\n".join(lines)


def main():
    BOOKMARKS_DIR.mkdir(parents=True, exist_ok=True)

    # Load tracking data
    tracking: dict[str, Any]
    if TRACKING_FILE.exists():
        with open(TRACKING_FILE) as f:
            tracking = json.load(f)
    else:
        tracking = {"converted": [], "last_run": None}

    existing_ids = set(tracking["converted"])

    # Discover page files
    page_files = sorted(glob.glob("/tmp/bm_page*.json"))
    if not page_files:
        print("No page files found at /tmp/bm_page*.json")
        print("Run 'uv run python scripts/fetch_bookmarks.py' first.")
        return

    # Load all tweets from all pages
    all_tweets: list[dict] = []
    for pf in page_files:
        with open(pf) as f:
            data = json.load(f)
        all_tweets.extend(data.get("tweets", []))

    print(f"Total tweets in page files: {len(all_tweets)}")
    print(f"Already converted: {len(existing_ids)}")

    new_count = 0
    skipped = 0

    for t in all_tweets:
        tid = t["id"]
        if tid in existing_ids:
            skipped += 1
            continue

        screen = t.get("author", {}).get("screenName", "unknown")
        filename = f"{tid}_{sanitize_filename(screen)}.md"
        filepath = BOOKMARKS_DIR / filename

        md = tweet_to_markdown(t)
        with open(filepath, "w") as f:
            f.write(md)

        existing_ids.add(tid)
        new_count += 1

    # Update tracking file
    tracking["converted"] = sorted(existing_ids)
    tracking["last_run"] = datetime.now(timezone.utc).isoformat()
    tracking["total_converted"] = len(existing_ids)

    with open(TRACKING_FILE, "w") as f:
        json.dump(tracking, f, indent=2)

    print(f"New files created: {new_count}")
    print(f"Skipped (already converted): {skipped}")
    print(f"Total converted to date: {len(existing_ids)}")


if __name__ == "__main__":
    main()
