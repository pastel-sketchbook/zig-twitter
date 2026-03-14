---
name: using-twitter-cli
description: >
  Operate Twitter/X from the terminal using the zig-twitter CLI binary.
  Read feeds, search tweets, view profiles, post tweets, like, retweet,
  and bookmark — all via structured JSON output for AI-driven workflows.
  Use when asked to read Twitter, post tweets, search Twitter, check a
  user's profile, manage likes/bookmarks/retweets, or automate Twitter tasks.
---

# Using the zig-twitter CLI

The `zig-twitter` binary is a compiled CLI that talks directly to Twitter's GraphQL API using cookie-based auth. All read commands support `--json` for structured output, making it ideal for AI-driven analysis and automation.

## Prerequisites

Two environment variables must be set:

- `TWITTER_AUTH_TOKEN` — the `auth_token` cookie from x.com
- `TWITTER_CT0` — the `ct0` cookie from x.com

If either is missing, every command will fail with an auth error.

## Binary location

From the repo root: `zig-out/bin/zig-twitter`

Build first if needed: `zig build`

## Command reference

### Reading tweets

```bash
# Home timeline (algorithmic "For You")
zig-out/bin/zig-twitter feed --json

# Chronological following feed
zig-out/bin/zig-twitter feed --type following --json

# Limit results
zig-out/bin/zig-twitter feed --max 10 --json

# Apply engagement score filtering (drops low-quality tweets)
zig-out/bin/zig-twitter feed --filter --json

# Bookmarked tweets
zig-out/bin/zig-twitter favorites --json

# Search (Top, Latest, Photos, Videos)
zig-out/bin/zig-twitter search "zig programming" --json
zig-out/bin/zig-twitter search "zig programming" --type Latest --json

# Single tweet with replies
zig-out/bin/zig-twitter tweet 1234567890 --json
# Also accepts full URLs:
zig-out/bin/zig-twitter tweet "https://x.com/user/status/1234567890" --json

# Twitter List timeline
zig-out/bin/zig-twitter list 1234567890 --json
```

### Reading user data

```bash
# User profile
zig-out/bin/zig-twitter user elonmusk --json

# User's tweets
zig-out/bin/zig-twitter user-posts elonmusk --json --max 20

# User's liked tweets
zig-out/bin/zig-twitter likes elonmusk --json

# Followers / following
zig-out/bin/zig-twitter followers elonmusk --json
zig-out/bin/zig-twitter following elonmusk --json
```

### Write actions

```bash
# Post a tweet
zig-out/bin/zig-twitter post "Hello from zig-twitter!"

# Reply to a tweet
zig-out/bin/zig-twitter post "Great point!" --reply-to 1234567890

# Delete a tweet
zig-out/bin/zig-twitter delete 1234567890

# Like / unlike
zig-out/bin/zig-twitter like 1234567890
zig-out/bin/zig-twitter unlike 1234567890

# Retweet / undo retweet
zig-out/bin/zig-twitter rt 1234567890
zig-out/bin/zig-twitter unrt 1234567890

# Bookmark / remove bookmark
zig-out/bin/zig-twitter favorite 1234567890
zig-out/bin/zig-twitter unfavorite 1234567890
```

Write commands produce no stdout. Status goes to stderr. Exit code 0 = success.

### Pagination

All list endpoints support cursor-based pagination:

```bash
# First page
zig-out/bin/zig-twitter feed --json --max 20
# Response: { "tweets": [...], "cursor": "DAACCgACGV..." }

# Next page — pass the cursor back
zig-out/bin/zig-twitter feed --json --max 20 --cursor "DAACCgACGV..."
```

### Saving and loading

```bash
# Save tweets to a JSON file
zig-out/bin/zig-twitter feed --json --output tweets.json

# Load tweets from a previously saved file
zig-out/bin/zig-twitter feed --json --input tweets.json
```

## JSON output contract

### Tweet endpoints (`feed`, `favorites`, `search`, `user-posts`, `likes`, `tweet`, `list`)

```json
{
  "tweets": [
    {
      "id": "1234567890",
      "text": "Tweet content here",
      "createdAt": "2025-01-15T12:00:00.000Z",
      "author": {
        "id": "111",
        "name": "Display Name",
        "screenName": "handle",
        "verified": true,
        "profileImageUrl": "https://..."
      },
      "replyCount": 5,
      "retweetCount": 10,
      "likeCount": 42,
      "viewCount": 1000,
      "bookmarkCount": 3,
      "isRetweet": false,
      "retweetedBy": null,
      "media": [],
      "quotedTweet": { "..." : "omitted when absent" }
    }
  ],
  "cursor": "DAACCgACGV..." 
}
```

### User list endpoints (`followers`, `following`)

```json
{ "users": [ { "id": "...", "name": "...", "screenName": "..." } ], "cursor": "..." }
```

### Single user endpoint (`user`)

```json
{
  "id": "...",
  "name": "...",
  "screenName": "...",
  "bio": "...",
  "followers": 1000,
  "following": 500,
  "tweets": 2000,
  "likes": 5000,
  "verified": true,
  "profileImageUrl": "https://..."
}
```

**Key conventions:**
- All JSON keys are **camelCase**
- `quotedTweet` is omitted (not null) when absent
- `retweetedBy` is explicitly `null` when not a retweet
- Errors go to stderr with `Error: ...` prefix and exit code 1

## AI workflow patterns

### Summarize your feed

```bash
zig-out/bin/zig-twitter feed --json --max 30 --filter
```

Parse the JSON, then summarize the top tweets by engagement or topic.

### Monitor a topic

```bash
zig-out/bin/zig-twitter search "topic" --type Latest --json --max 50
```

Analyze sentiment, extract key opinions, or track breaking news.

### Profile research

```bash
# Get profile overview
zig-out/bin/zig-twitter user targetuser --json

# Get their recent tweets for analysis
zig-out/bin/zig-twitter user-posts targetuser --json --max 50
```

### Engagement analysis

```bash
# Fetch tweets, then analyze likeCount, retweetCount, viewCount
zig-out/bin/zig-twitter feed --json --max 100
```

Calculate engagement rates, find viral content, identify trending topics.

### Compose and post

After drafting content, post it:

```bash
zig-out/bin/zig-twitter post "Carefully crafted tweet text here"
```

### Batch interactions

Like or bookmark multiple tweets by iterating over IDs from a prior `--json` read:

```bash
zig-out/bin/zig-twitter like TWEET_ID_1
zig-out/bin/zig-twitter favorite TWEET_ID_2
```

## Known limitations

- **`search` may return 404**: Twitter's SearchTimeline endpoint requires an `X-Client-Transaction-Id` header generated by a complex anti-bot protocol. This is not yet implemented in the Zig port. Other endpoints work fine.
- Auth tokens expire — if commands start failing, refresh `TWITTER_AUTH_TOKEN` and `TWITTER_CT0` from your browser.

## Python scripts

Helper scripts live in `scripts/` at the repo root and are **always** run via `uv run python` — never bare `python3` or `pip install`.

```bash
# Fetch bookmarks and convert to markdown
uv run python scripts/fetch_bookmarks.py      # fetches pages to /tmp/bm_page*.json
uv run python scripts/convert_bookmarks.py    # converts JSON to bookmarks/*.md with dedup
```

- `bookmarks/` is git-ignored — it holds personal data
- `bookmarks/converted_ids.json` tracks which tweet IDs have been converted for incremental runs
- `scripts/` is git-tracked

## Safety

- **Always confirm with the user before executing write commands** (post, delete, like, rt, favorite). Read commands are safe to run freely.
- Never expose or log the auth token values.
