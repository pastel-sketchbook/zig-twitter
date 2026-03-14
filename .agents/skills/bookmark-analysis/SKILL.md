---
name: bookmark-analysis
description: >
  Analyze Twitter/X bookmarks exported by zig-twitter. Produces comprehensive
  reports on topics, authors, engagement, media, hashtags, linked domains, and
  time patterns. Supports text and JSON output. Use when asked to analyze
  bookmarks, review bookmark trends, compare bookmark periods, or generate
  bookmark statistics.
---

# Bookmark Analysis

Analyze bookmarks fetched by the zig-twitter CLI and exported via the Python
helper scripts. The full pipeline is: **fetch -> convert -> analyze**.

## Prerequisites

1. Bookmarks must be fetched first:
   ```bash
   task bookmarks:fetch           # default 5 pages (1000 tweets)
   task bookmarks:fetch -- --pages 10  # 10 pages (2000 tweets)
   ```
   This saves pages to `/tmp/bm_page*.json`.

2. Python scripts run via `uv run python` — never bare `python3`.

## Quick start

```bash
# Full text report (reads /tmp/bm_page*.json by default)
task bookmarks:analyze

# Filter by topic (prefix match — 'ai' matches 'AI/ML', 'kube' matches 'Kubernetes/Cloud')
task bookmarks:analyze -- --topic ai

# Filter by year
task bookmarks:analyze -- --period 2025

# Filter by year-month
task bookmarks:analyze -- --period 2025-11

# Combine topic + period filters
task bookmarks:analyze -- --topic kube --period 2025

# JSON output for programmatic use
task bookmarks:analyze -- --json

# Combine all filters
task bookmarks:analyze -- --topic ai --period 2026 --top 30 --json

# List available topic names
task bookmarks:analyze -- --list-topics

# Analyze a specific saved file
uv run python scripts/analyze_bookmarks.py --input bookmarks_2025.json

# Analyze multiple files
uv run python scripts/analyze_bookmarks.py --input /tmp/bm_page1.json /tmp/bm_page2.json
```

## What the report covers

| Section               | Description                                                 |
| :-------------------- | :---------------------------------------------------------- |
| Summary               | Total tweets, unique authors, verified %, media/URL/QT %    |
| Top Authors           | Most-bookmarked accounts with display names                 |
| Language Distribution | Tweet language breakdown (en, ko, zh, ja, etc.)             |
| Media Types           | Photo, video, animated_gif counts                           |
| Engagement Stats      | Total/avg/median/max for likes, RTs, replies, views, etc.   |
| Top by Views          | Most viral bookmarks                                        |
| Top by Likes          | Most liked bookmarks                                        |
| Topic Distribution    | Keyword-based topic classification (AI/ML, K8s, etc.)       |
| Hashtags              | Most frequent hashtags                                      |
| Linked Domains        | Most linked-to websites (github.com, youtube.com, etc.)     |
| Engagement Tiers      | Distribution by like count buckets (100K+, 10K-100K, etc.)  |
| Date Distribution     | Bookmarks by month                                          |
| Day of Week           | Bookmarks by day of week                                    |

## Topic keywords

Topics are classified by keyword matching against tweet text and author handle.
The keyword map lives in `scripts/analyze_bookmarks.py` in the `TOPICS` dict.
Edit it to add/remove topics or refine keyword lists.

Current topics: AI/ML, Kubernetes/Cloud, Dev Tools/Editors, Programming Languages,
Open Source/GitHub, Systems/Low-level, Web/Frontend, Databases, Space/Science,
Productivity/Career.

## Comparing time periods

To compare bookmarks across different periods, save fetched pages with
descriptive names and analyze them separately:

```bash
# Fetch and rename for archival
task bookmarks:fetch -- --pages 10
cp /tmp/bm_page*.json ~/bookmark-archives/2025/

# Later, analyze a specific period
uv run python scripts/analyze_bookmarks.py --input ~/bookmark-archives/2025/bm_page*.json
uv run python scripts/analyze_bookmarks.py --input ~/bookmark-archives/2026/bm_page*.json
```

## JSON output

Pass `--json` for machine-readable output. The JSON structure mirrors the text
report sections:

```json
{
  "summary": { "total_tweets": 2000, "unique_authors": 964, ... },
  "top_authors": [ { "handle": "...", "name": "...", "count": 58 }, ... ],
  "languages": [ { "lang": "en", "count": 1583, "pct": 79.1 }, ... ],
  "topics": [ { "topic": "AI/ML", "count": 1053, "pct": 52.6 }, ... ],
  "engagement": { "likes": { "total": ..., "avg": ..., "median": ..., "max": ... }, ... },
  ...
}
```

This is useful for piping into `jq`, DuckDB, or feeding back to an AI agent
for deeper analysis.

## Full pipeline

```bash
# 1. Fetch bookmarks from Twitter
task bookmarks:fetch -- --pages 10

# 2. Convert to individual markdown files (with dedup)
task bookmarks:convert

# 3. Analyze
task bookmarks:analyze

# Or analyze with JSON output
task bookmarks:analyze -- --json
```
