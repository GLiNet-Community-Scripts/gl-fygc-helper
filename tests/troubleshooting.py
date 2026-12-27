#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Check that every dashboard problem links to exactly one documented explanation."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
ui = (root / 'src/www/fygc.js').read_text()
guide = (root / 'docs/troubleshooting.md').read_text()
codes = re.findall(r"^    (\w+):\['(\d{3})','([^']+)'\]", ui, re.M)
assert len(codes) >= 32
assert len({name for name, _, _ in codes}) == len({n for _, n, _ in codes}) == len(codes)
assert 'docs/troubleshooting.md#fygc-' in ui
assert re.findall(r'^## FYGC-(\d+)$', guide, re.M) == [n for _, n, _ in codes]
for _, n, title in codes:
    assert f'## FYGC-{n}\n\n**{title}**\n\n' in guide
for url in re.findall(r'\]\(([^)]+)\)', guide):
    if url.startswith('https://'):
        continue
    filename, _, anchor = url.partition('#')
    text = (root / 'docs' / filename).read_text()
    if anchor:
        assert anchor in [line.lstrip('# ').lower().replace(' ', '-') for line in text.splitlines()
                          if line.startswith('#')], url
assert 'contact support' not in (guide + ui).lower()
print(len(codes), 'dashboard codes and troubleshooting links checked')
