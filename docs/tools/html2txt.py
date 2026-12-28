#!/usr/bin/env python3
"""Extract plain text from a captured HTML page.

Usage:
    python3 html2txt.py <page.html>

Skips script/style/svg content; when a main/article/page-content region
is present, only that region is emitted.
"""
import re
import sys
from html.parser import HTMLParser

BLOCK_TAGS = {
    "p", "div", "h1", "h2", "h3", "h4", "h5", "li", "tr", "br",
    "section", "article", "table", "hr",
}
SKIP_TAGS = {"script", "style", "noscript", "svg"}


class TextExtractor(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out = []
        self.skip = 0
        self.in_main = 0
        self.main_depth = 0
        self.found_main = False

    def handle_starttag(self, tag, attrs):
        attr = dict(attrs)
        if tag in SKIP_TAGS:
            self.skip += 1
        if tag in BLOCK_TAGS:
            self.out.append("\n")
        if tag in ("h1", "h2", "h3", "h4"):
            self.out.append("\n" + "#" * int(tag[1]) + " ")
        if tag == "li":
            self.out.append("- ")
        if tag in ("td", "th"):
            self.out.append(" | ")
        classes = attr.get("class") or ""
        if (
            tag in ("main", "article")
            or attr.get("id") in ("MainContent", "main-content")
            or "page-content" in classes
            or "rte" in classes
        ):
            self.main_depth += 1
            self.found_main = True

    def handle_endtag(self, tag):
        if tag in SKIP_TAGS and self.skip > 0:
            self.skip -= 1
        if tag in ("p", "div", "h1", "h2", "h3", "h4", "li", "tr", "table"):
            self.out.append("\n")
        if tag in ("main", "article") and self.main_depth > 0:
            self.main_depth -= 1

    def handle_data(self, data):
        if self.skip:
            return
        if self.found_main and self.main_depth == 0:
            return
        self.out.append(data)


def to_text(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        source = f.read()
    parser = TextExtractor()
    parser.feed(source)
    text = "".join(parser.out)
    text = re.sub(r"[ \t]+", " ", text)
    text = re.sub(r" *\n *", "\n", text)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()


if __name__ == "__main__":
    print(to_text(sys.argv[1]))
