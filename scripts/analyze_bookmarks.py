#!/usr/bin/env python3
"""Analyze bookmarks exported by convert_bookmarks.py.

Reads /tmp/bm_page*.json (raw fetched data) and produces a comprehensive
analysis report covering authors, topics, engagement, media, dates, hashtags,
linked domains, and engagement tiers.

Usage:
    uv run python scripts/analyze_bookmarks.py
    uv run python scripts/analyze_bookmarks.py --input /tmp/bm_page*.json
    uv run python scripts/analyze_bookmarks.py --input bookmarks_2025.json
    uv run python scripts/analyze_bookmarks.py --top 30
    uv run python scripts/analyze_bookmarks.py --json
    uv run python scripts/analyze_bookmarks.py --topic ai
    uv run python scripts/analyze_bookmarks.py --topic kube --period 2025
    uv run python scripts/analyze_bookmarks.py --list-topics
"""

from __future__ import annotations

import argparse
import glob
import json
import re
import sys
from collections import Counter
from datetime import datetime

# ---------------------------------------------------------------------------
# Topic keyword map — edit to taste
# ---------------------------------------------------------------------------
TOPICS: dict[str, list[str]] = {
    "AI/ML": [
        "ai",
        "llm",
        "gpt",
        "claude",
        "gemini",
        "openai",
        "anthropic",
        "machine learning",
        "deep learning",
        "neural",
        "transformer",
        "model",
        "inference",
        "training",
        "fine-tun",
        "rag",
        "agent",
        "prompt",
        "diffusion",
        "embedding",
        "tokenizer",
        "huggingface",
    ],
    "Kubernetes/Cloud": [
        "kubernetes",
        "k8s",
        "docker",
        "container",
        "helm",
        "aws",
        "azure",
        "gcp",
        "cloud",
        "terraform",
        "eks",
        "aks",
        "gke",
        "devops",
        "cicd",
        "ci/cd",
        "deploy",
        "argocd",
        "istio",
    ],
    "Dev Tools/Editors": [
        "neovim",
        "vim",
        "vscode",
        "zed",
        "cursor",
        "terminal",
        "cli ",
        "editor",
        "ide",
        "tmux",
        "wezterm",
        "ghostty",
        "alacritty",
        "kitty",
        "helix",
    ],
    "Programming Languages": [
        "rust",
        "zig",
        "golang",
        " go ",
        "python",
        "typescript",
        "javascript",
        "swift",
        "c++",
        "haskell",
        "elixir",
        "ruby",
        "kotlin",
        "java ",
        "scala",
        "ocaml",
    ],
    "Open Source/GitHub": [
        "open source",
        "open-source",
        "github",
        "repo",
        "repository",
        "release",
        "library",
        "framework",
        "package",
    ],
    "Systems/Low-level": [
        "linux",
        "kernel",
        "syscall",
        "memory",
        "allocator",
        "assembly",
        "compiler",
        "wasm",
        "webassembly",
        "simd",
        "gpu",
        "cuda",
    ],
    "Web/Frontend": [
        "react",
        "nextjs",
        "svelte",
        "solid",
        "html",
        "css",
        "tailwind",
        "web",
        "browser",
        "frontend",
    ],
    "Databases": [
        "postgres",
        "sqlite",
        "mysql",
        "redis",
        "database",
        "sql",
        "nosql",
        "duckdb",
        "clickhouse",
        "mongo",
    ],
    "Space/Science": [
        "spacex",
        "starship",
        "rocket",
        "mars",
        "nasa",
        "satellite",
        "orbit",
        "launch",
    ],
    "Productivity/Career": [
        "productivity",
        "career",
        "interview",
        "resume",
        "salary",
        "startup",
        "founder",
        "hiring",
    ],
}


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


def format_number(n: int) -> str:
    if n >= 1_000_000:
        return f"{n / 1_000_000:.1f}M"
    if n >= 1_000:
        return f"{n / 1_000:.1f}K"
    return str(n)


def parse_tweet_date(t: dict) -> datetime | None:
    """Parse a tweet's createdAt into a datetime, or None on failure."""
    created = t.get("createdAt", "")
    try:
        return datetime.strptime(created, "%a %b %d %H:%M:%S %z %Y")
    except (ValueError, TypeError):
        return None


def filter_by_period(tweets: list[dict], period: str) -> list[dict]:
    """Filter tweets by period string: 'YYYY' or 'YYYY-MM'."""
    parts = period.split("-")
    if len(parts) == 1:
        # Year only: "2025"
        year = int(parts[0])
        return [
            t
            for t in tweets
            if (dt := parse_tweet_date(t)) is not None and dt.year == year
        ]
    elif len(parts) == 2:
        # Year-month: "2025-11"
        year, month = int(parts[0]), int(parts[1])
        return [
            t
            for t in tweets
            if (dt := parse_tweet_date(t)) is not None
            and dt.year == year
            and dt.month == month
        ]
    else:
        print(
            f"Error: invalid period '{period}'. Use YYYY or YYYY-MM.", file=sys.stderr
        )
        sys.exit(1)


def match_topic(text: str, topic: str) -> bool:
    """Return True if *text* matches any keyword for *topic*."""
    keywords = TOPICS.get(topic)
    if keywords is None:
        return False
    return any(kw in text for kw in keywords)


def filter_by_topic(tweets: list[dict], topic_query: str) -> list[dict]:
    """Filter tweets that match a topic name (case-insensitive prefix match).

    The query is matched against TOPICS keys with case-insensitive prefix
    matching, so 'ai' matches 'AI/ML', 'kube' matches 'Kubernetes/Cloud', etc.
    If no topic matches, prints available topics and exits.
    """
    query_lower = topic_query.lower()
    matched_topic: str | None = None
    for key in TOPICS:
        if key.lower().startswith(query_lower) or key.lower() == query_lower:
            matched_topic = key
            break

    if matched_topic is None:
        print(f"Error: no topic matching '{topic_query}'.", file=sys.stderr)
        print("Available topics:", file=sys.stderr)
        for key in TOPICS:
            print(f"  - {key}", file=sys.stderr)
        sys.exit(1)

    print(f"Filtering by topic: {matched_topic}", file=sys.stderr)
    return [
        t
        for t in tweets
        if match_topic(
            (t.get("text", "") + " " + t["author"].get("screenName", "")).lower(),
            matched_topic,
        )
    ]


def load_tweets(patterns: list[str]) -> list[dict]:
    """Load tweets from one or more JSON files / glob patterns."""
    all_tweets: list[dict] = []
    paths: list[str] = []
    for pat in patterns:
        matched = sorted(glob.glob(pat))
        if not matched:
            print(f"Warning: no files matched '{pat}'", file=sys.stderr)
        paths.extend(matched)

    if not paths:
        print("Error: no input files found.", file=sys.stderr)
        print(
            "Run 'task bookmarks:fetch' first, or pass --input <files>.",
            file=sys.stderr,
        )
        sys.exit(1)

    seen_ids: set[str] = set()
    for p in paths:
        with open(p) as f:
            data = json.load(f)
        tweets = data.get("tweets", data) if isinstance(data, dict) else data
        if isinstance(tweets, dict):
            tweets = [tweets]
        for t in tweets:
            tid = t.get("id", "")
            if tid and tid not in seen_ids:
                seen_ids.add(tid)
                all_tweets.append(t)

    return all_tweets


def extract_domain(url: str) -> str | None:
    m = re.match(r"https?://(?:www\.)?([^/]+)", url)
    return m.group(1) if m else None


# ---------------------------------------------------------------------------
# Analysis sections
# ---------------------------------------------------------------------------


def section_summary(tweets: list[dict]) -> dict:
    unique_authors = len(set(t["author"]["screenName"] for t in tweets))
    langs = Counter(t.get("lang", "unknown") for t in tweets)
    has_media = sum(1 for t in tweets if t.get("media"))
    has_urls = sum(1 for t in tweets if t.get("urls"))
    has_qt = sum(1 for t in tweets if t.get("quotedTweet"))
    is_rt = sum(1 for t in tweets if t.get("isRetweet"))
    verified = sum(1 for t in tweets if t["author"].get("verified"))
    return {
        "total_tweets": len(tweets),
        "unique_authors": unique_authors,
        "avg_per_author": round(len(tweets) / unique_authors, 1)
        if unique_authors
        else 0,
        "verified_pct": round(verified / len(tweets) * 100, 1),
        "top_language": langs.most_common(1)[0] if langs else ("?", 0),
        "with_media_pct": round(has_media / len(tweets) * 100, 1),
        "with_urls_pct": round(has_urls / len(tweets) * 100, 1),
        "with_quoted_pct": round(has_qt / len(tweets) * 100, 1),
        "retweets_pct": round(is_rt / len(tweets) * 100, 1),
    }


def section_top_authors(tweets: list[dict], top_n: int) -> list[tuple[str, str, int]]:
    authors = Counter(t["author"]["screenName"] for t in tweets)
    results = []
    for handle, count in authors.most_common(top_n):
        name = next(
            t["author"]["name"] for t in tweets if t["author"]["screenName"] == handle
        )
        results.append((handle, name, count))
    return results


def section_languages(
    tweets: list[dict], top_n: int = 10
) -> list[tuple[str, int, float]]:
    langs = Counter(t.get("lang", "unknown") for t in tweets)
    return [
        (lang, count, round(count / len(tweets) * 100, 1))
        for lang, count in langs.most_common(top_n)
    ]


def section_media(tweets: list[dict]) -> dict:
    media_types = Counter()
    for t in tweets:
        for m in t.get("media", []):
            media_types[m.get("type", "unknown")] += 1
    return dict(media_types.most_common())


def section_engagement(tweets: list[dict]) -> dict[str, dict]:
    keys = ["likes", "retweets", "replies", "quotes", "views", "bookmarks"]
    stats: dict[str, dict] = {}
    for key in keys:
        vals = sorted(t.get("metrics", {}).get(key, 0) for t in tweets)
        total = sum(vals)
        n = len(vals)
        stats[key] = {
            "total": total,
            "avg": round(total / n) if n else 0,
            "median": vals[n // 2] if n else 0,
            "max": vals[-1] if n else 0,
        }
    return stats


def section_top_by_metric(
    tweets: list[dict],
    metric: str,
    top_n: int,
) -> list[dict]:
    ranked = sorted(
        tweets,
        key=lambda t: t.get("metrics", {}).get(metric, 0),
        reverse=True,
    )
    results = []
    for t in ranked[:top_n]:
        m = t.get("metrics", {})
        results.append(
            {
                "id": t["id"],
                "author": t["author"]["screenName"],
                "text": t.get("text", "")[:100].replace("\n", " "),
                metric: m.get(metric, 0),
                "likes": m.get("likes", 0),
                "views": m.get("views", 0),
            }
        )
    return results


def section_topics(tweets: list[dict]) -> list[tuple[str, int, float]]:
    topic_counts = Counter()
    for t in tweets:
        text = (t.get("text", "") + " " + t["author"].get("screenName", "")).lower()
        for topic, keywords in TOPICS.items():
            if any(kw in text for kw in keywords):
                topic_counts[topic] += 1
    return [
        (topic, count, round(count / len(tweets) * 100, 1))
        for topic, count in topic_counts.most_common()
    ]


def section_hashtags(tweets: list[dict], top_n: int = 25) -> list[tuple[str, int]]:
    hashtags = Counter()
    for t in tweets:
        for tag in re.findall(r"#(\w+)", t.get("text", "")):
            hashtags[tag.lower()] += 1
    return hashtags.most_common(top_n)


def section_domains(tweets: list[dict], top_n: int = 20) -> list[tuple[str, int]]:
    domains = Counter()
    for t in tweets:
        for url in t.get("urls", []):
            d = extract_domain(url)
            if d:
                domains[d] += 1
    return domains.most_common(top_n)


def section_engagement_tiers(tweets: list[dict]) -> list[tuple[str, int, float]]:
    tiers = {"100K+": 0, "10K-100K": 0, "1K-10K": 0, "100-1K": 0, "<100": 0}
    for t in tweets:
        likes = t.get("metrics", {}).get("likes", 0)
        if likes >= 100_000:
            tiers["100K+"] += 1
        elif likes >= 10_000:
            tiers["10K-100K"] += 1
        elif likes >= 1_000:
            tiers["1K-10K"] += 1
        elif likes >= 100:
            tiers["100-1K"] += 1
        else:
            tiers["<100"] += 1
    return [
        (tier, count, round(count / len(tweets) * 100, 1))
        for tier, count in tiers.items()
    ]


def section_date_distribution(tweets: list[dict]) -> list[tuple[str, int]]:
    months: Counter[str] = Counter()
    for t in tweets:
        created = t.get("createdAt", "")
        try:
            dt = datetime.strptime(created, "%a %b %d %H:%M:%S %z %Y")
            months[dt.strftime("%Y-%m")] += 1
        except (ValueError, TypeError):
            months["unknown"] += 1
    return sorted(months.items())


def section_day_of_week(tweets: list[dict]) -> list[tuple[str, int]]:
    days: Counter[str] = Counter()
    for t in tweets:
        created = t.get("createdAt", "")
        try:
            dt = datetime.strptime(created, "%a %b %d %H:%M:%S %z %Y")
            days[dt.strftime("%A")] += 1
        except (ValueError, TypeError):
            pass
    order = [
        "Monday",
        "Tuesday",
        "Wednesday",
        "Thursday",
        "Friday",
        "Saturday",
        "Sunday",
    ]
    return [(d, days.get(d, 0)) for d in order]


# ---------------------------------------------------------------------------
# Output formatters
# ---------------------------------------------------------------------------


def print_text_report(
    tweets: list[dict], top_n: int, period: str | None = None
) -> None:
    n = len(tweets)
    label = f" [{period}]" if period else ""
    print(f"=== BOOKMARK ANALYSIS ({n} tweets){label} ===\n")

    # Summary
    s = section_summary(tweets)
    print("## SUMMARY")
    print(f"  Total tweets:      {s['total_tweets']}")
    print(
        f"  Unique authors:    {s['unique_authors']} (avg {s['avg_per_author']} bookmarks/author)"
    )
    print(f"  Verified authors:  {s['verified_pct']}%")
    print(f"  With media:        {s['with_media_pct']}%")
    print(f"  With URLs:         {s['with_urls_pct']}%")
    print(f"  With quoted tweet: {s['with_quoted_pct']}%")
    print(f"  Retweets:          {s['retweets_pct']}%")

    # Top authors
    print(f"\n## TOP {top_n} AUTHORS (most bookmarked)")
    for handle, name, count in section_top_authors(tweets, top_n):
        print(f"  {count:>3}x  @{handle} ({name})")

    # Languages
    print("\n## LANGUAGE DISTRIBUTION")
    for lang, count, pct in section_languages(tweets):
        print(f"  {lang:>5}: {count:>4} ({pct}%)")

    # Media
    print("\n## MEDIA TYPES")
    for mtype, count in section_media(tweets).items():
        print(f"  {mtype}: {count}")

    # Engagement stats
    print("\n## ENGAGEMENT STATS")
    for key, st in section_engagement(tweets).items():
        print(
            f"  {key:>10}: total={st['total']:>10,}  "
            f"avg={st['avg']:>8,}  median={st['median']:>6,}  "
            f"max={st['max']:>10,}"
        )

    # Most viral
    print(f"\n## TOP {top_n} MOST VIRAL (by views)")
    for r in section_top_by_metric(tweets, "views", top_n):
        print(
            f"  {r['views']:>10,} views | {r['likes']:>7,} likes | "
            f"@{r['author']}: {r['text']}"
        )

    # Most liked
    print(f"\n## TOP {top_n} MOST LIKED")
    for r in section_top_by_metric(tweets, "likes", top_n):
        print(
            f"  {r['likes']:>7,} likes | {r['views']:>10,} views | "
            f"@{r['author']}: {r['text']}"
        )

    # Topics
    print("\n## TOPIC DISTRIBUTION")
    for topic, count, pct in section_topics(tweets):
        bar = "#" * (count // 10)
        print(f"  {topic:<25} {count:>4} ({pct:>5}%) {bar}")

    # Hashtags
    print("\n## TOP 25 HASHTAGS")
    for tag, count in section_hashtags(tweets, 25):
        print(f"  #{tag}: {count}")

    # Domains
    print("\n## TOP 20 LINKED DOMAINS")
    for domain, count in section_domains(tweets, 20):
        print(f"  {count:>4}x  {domain}")

    # Engagement tiers
    print("\n## ENGAGEMENT TIERS (by likes)")
    for tier, count, pct in section_engagement_tiers(tweets):
        print(f"  {tier:>10}: {count:>4} ({pct}%)")

    # Date distribution
    print("\n## DATE DISTRIBUTION (by month)")
    for month, count in section_date_distribution(tweets):
        bar = "#" * (count // 2)
        print(f"  {month}: {count:>4} {bar}")

    # Day of week
    print("\n## DAY OF WEEK")
    for day, count in section_day_of_week(tweets):
        bar = "#" * (count // 3)
        print(f"  {day:>9}: {count:>4} {bar}")


def print_json_report(
    tweets: list[dict], top_n: int, period: str | None = None
) -> None:
    report = {
        "period": period,
        "summary": section_summary(tweets),
        "top_authors": [
            {"handle": h, "name": n, "count": c}
            for h, n, c in section_top_authors(tweets, top_n)
        ],
        "languages": [
            {"lang": lang, "count": c, "pct": p}
            for lang, c, p in section_languages(tweets)
        ],
        "media_types": section_media(tweets),
        "engagement": section_engagement(tweets),
        "top_by_views": section_top_by_metric(tweets, "views", top_n),
        "top_by_likes": section_top_by_metric(tweets, "likes", top_n),
        "topics": [
            {"topic": t, "count": c, "pct": p} for t, c, p in section_topics(tweets)
        ],
        "hashtags": [{"tag": t, "count": c} for t, c in section_hashtags(tweets, 25)],
        "domains": [{"domain": d, "count": c} for d, c in section_domains(tweets, 20)],
        "engagement_tiers": [
            {"tier": t, "count": c, "pct": p}
            for t, c, p in section_engagement_tiers(tweets)
        ],
        "date_distribution": [
            {"month": m, "count": c} for m, c in section_date_distribution(tweets)
        ],
        "day_of_week": [{"day": d, "count": c} for d, c in section_day_of_week(tweets)],
    }
    print(json.dumps(report, indent=2))


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Analyze bookmarks fetched by fetch_bookmarks.py",
    )
    parser.add_argument(
        "--input",
        "-i",
        nargs="+",
        default=["/tmp/bm_page*.json"],
        help="Input JSON files or glob patterns (default: /tmp/bm_page*.json)",
    )
    parser.add_argument(
        "--top",
        "-n",
        type=int,
        default=15,
        help="Number of items in top-N lists (default: 15)",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Output analysis as JSON instead of text",
    )
    parser.add_argument(
        "--period",
        "-p",
        type=str,
        default=None,
        help="Filter by period: YYYY (e.g. 2025) or YYYY-MM (e.g. 2025-11)",
    )
    parser.add_argument(
        "--topic",
        "-t",
        type=str,
        default=None,
        help="Filter by topic (prefix match, e.g. 'ai', 'kube', 'dev'). "
        "Use --list-topics to see available topics.",
    )
    parser.add_argument(
        "--list-topics",
        action="store_true",
        help="List available topic names and exit",
    )
    args = parser.parse_args()

    if args.list_topics:
        print("Available topics:")
        for key, keywords in TOPICS.items():
            print(f"  {key}: {', '.join(keywords[:6])}...")
        sys.exit(0)

    tweets = load_tweets(args.input)
    if not tweets:
        print("No tweets found.", file=sys.stderr)
        sys.exit(1)

    if args.period:
        tweets = filter_by_period(tweets, args.period)
        if not tweets:
            print(f"No tweets found for period '{args.period}'.", file=sys.stderr)
            sys.exit(1)

    if args.topic:
        tweets = filter_by_topic(tweets, args.topic)
        if not tweets:
            print(f"No tweets found for topic '{args.topic}'.", file=sys.stderr)
            sys.exit(1)

    if args.json:
        print_json_report(tweets, args.top, args.period)
    else:
        print_text_report(tweets, args.top, args.period)


if __name__ == "__main__":
    main()
