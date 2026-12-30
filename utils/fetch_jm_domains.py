#!/usr/bin/env python3
"""Fetch latest JMComic access domains from https://jmcomicvv.site.

Outputs jm_domains.json at the repository root containing:
- built_in: hardcoded fallback/default domains (18comic.vip, 18comic.ink)
- source:   the upstream publish page URL
- updated_at: UTC ISO-8601 timestamp (only updated when domain data changes)
- categories: ordered list of the 5 scraped categories
- domains:  deduplicated flat list (built_in first, then scraped categories)
"""

from __future__ import annotations

import json
import re
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from html.parser import HTMLParser
from pathlib import Path

SOURCE_URL = "https://jmcomicvv.site"
BUILT_IN_DOMAINS = [
    "https://18comic.vip",
    "https://18comic.ink",
]
API_DOMAINS = [
    "https://www.cdnhth.club",
    "https://www.cdngwc.cc",
    "https://www.cdngwc.net",
    "https://www.cdngwc.club",
]
TARGET_CATEGORIES = [
    ("international", "國際通用網域"),
    ("southeast_asia", "東南亞路線建議使用"),
    ("china", "內地網域"),
    ("first_line", "分流1"),
    ("second_line", "分流2"),
]
TARGET_CLASS_SET = {key for key, _ in TARGET_CATEGORIES}

REPO_ROOT = Path(__file__).resolve().parent.parent
OUTPUT_PATH = REPO_ROOT / "jm_domains.json"

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/131.0.0.0 Safari/537.36"
)

DOMAIN_RE = re.compile(
    r"^(?:https?://)?([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+)(?::\d+)?(?:/.*)?$"
)


class _PublishPageParser(HTMLParser):
    """Extract <span> text inside <div class="...">(target categories)</div>."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self._div_stack: list[str | None] = []
        self._in_span = False
        self._span_chunks: list[str] = []
        self.raw_items: dict[str, list[str]] = {
            key: [] for key, _ in TARGET_CATEGORIES
        }

    def _active_category(self) -> str | None:
        for cat in reversed(self._div_stack):
            if cat is not None:
                return cat
        return None

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        tag = tag.lower()
        if tag == "div":
            attr_map = dict(attrs)
            classes = (attr_map.get("class") or "").split()
            matched = next((c for c in classes if c in TARGET_CLASS_SET), None)
            self._div_stack.append(matched)
        elif tag == "span" and self._active_category() is not None:
            self._in_span = True
            self._span_chunks = []

    def handle_data(self, data: str) -> None:
        if self._in_span:
            self._span_chunks.append(data)

    def handle_endtag(self, tag: str) -> None:
        tag = tag.lower()
        if tag == "span" and self._in_span:
            cat = self._active_category()
            if cat is not None:
                text = "".join(self._span_chunks).strip()
                if text:
                    self.raw_items[cat].append(text)
            self._in_span = False
            self._span_chunks = []
        elif tag == "div" and self._div_stack:
            self._div_stack.pop()


def normalize_domain(raw: str) -> str | None:
    text = raw.strip()
    if not text or "@" in text or "email" in text.lower():
        return None
    if not DOMAIN_RE.match(text):
        return None
    if not text.startswith(("http://", "https://")):
        text = f"https://{text}"
    return text.rstrip("/")


def fetch_html(url: str, retries: int = 3, timeout: int = 20) -> str:
    last_error: Exception | None = None
    for attempt in range(1, retries + 1):
        try:
            req = urllib.request.Request(
                url,
                headers={
                    "User-Agent": USER_AGENT,
                    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                    "Accept-Language": "zh-TW,zh;q=0.9,en-US;q=0.8,en;q=0.7",
                },
            )
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                charset = resp.headers.get_content_charset() or "utf-8"
                return resp.read().decode(charset, errors="replace")
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            last_error = exc
            print(f"[attempt {attempt}/{retries}] Failed to fetch {url}: {exc}", file=sys.stderr)
            if attempt < retries:
                time.sleep(2 * attempt)
    raise RuntimeError(f"Failed to fetch {url} after {retries} attempts: {last_error}")


def build_manifest(html_text: str) -> dict:
    parser = _PublishPageParser()
    parser.feed(html_text)
    parser.close()

    categories: list[dict] = []
    scraped_count = 0
    flat_domains: list[str] = list(BUILT_IN_DOMAINS)
    seen_flat = set(flat_domains)

    for key, label in TARGET_CATEGORIES:
        cat_domains: list[str] = []
        seen_cat: set[str] = set()
        for raw in parser.raw_items.get(key, []):
            normalized = normalize_domain(raw)
            if normalized is None or normalized in seen_cat:
                continue
            seen_cat.add(normalized)
            cat_domains.append(normalized)
            scraped_count += 1
            if normalized not in seen_flat:
                seen_flat.add(normalized)
                flat_domains.append(normalized)
        categories.append(
            {
                "key": key,
                "label": label,
                "domains": cat_domains,
            }
        )

    if scraped_count == 0:
        raise RuntimeError("No valid domains were parsed from the publish page.")

    return {
        "source": SOURCE_URL,
        "updated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "built_in": list(BUILT_IN_DOMAINS),
        "api_domains": list(API_DOMAINS),
        "categories": categories,
        "domains": flat_domains,
    }


def _comparable_payload(data: dict) -> dict:
    return {
        "source": data.get("source"),
        "built_in": data.get("built_in"),
        "api_domains": data.get("api_domains"),
        "categories": data.get("categories"),
        "domains": data.get("domains"),
    }


def main() -> int:
    html_text = fetch_html(SOURCE_URL)
    manifest = build_manifest(html_text)

    if OUTPUT_PATH.exists():
        try:
            existing = json.loads(OUTPUT_PATH.read_text(encoding="utf-8"))
            if _comparable_payload(existing) == _comparable_payload(manifest):
                print("jm_domains.json is already up to date; no changes written.")
                return 0
        except (json.JSONDecodeError, OSError) as exc:
            print(f"Warning: could not read existing {OUTPUT_PATH}: {exc}", file=sys.stderr)

    OUTPUT_PATH.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"Updated {OUTPUT_PATH} with {len(manifest['domains'])} unique domains.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
