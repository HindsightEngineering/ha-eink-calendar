#!/usr/bin/env python3
"""Builds the hosted iPad demo from the page Home Assistant serves.

    python3 tools/ipad-demo/build.py out.html
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
PAGE = HERE.parents[1] / "custom_components" / "eink_calendar" / "web" / "index.html"
FONTS = (
    '<link rel="stylesheet" href="https://fonts.googleapis.com/css2?'
    'family=Caladea:wght@700&family=Inter:wght@400;500;600;700&family=Nunito:wght@600..800&display=swap">'
)
SEARCH = (
    "A family wall calendar that shows 3 days, a week or a month of Google Calendar events, and a dashboard with weather, upcoming events and countdowns, in bright colors, with a switch "
    "to an e-ink black-and-white look. Tap a day for details, add events, switch calendars on and off, and run a photo screensaver. "
    "Similar to a Skylight calendar or a kitchen wall display."
)

html = PAGE.read_text()
html = html.replace("<title>Wall Calendar</title>", f'<title>Wall calendar demo</title>\n<meta name="claude:search" content="{SEARCH}">')
html, n = re.subn(r'<style id="fonts">.*?</style>', FONTS, html, flags=re.S)
source = (HERE / "source.js").read_text()
assert n == 1 and "<!--SOURCE-->" in html and "</script" not in source
Path(sys.argv[1]).write_text(html.replace("<!--SOURCE-->", f"<script>\n{source}</script>"))
print("wrote", sys.argv[1])
