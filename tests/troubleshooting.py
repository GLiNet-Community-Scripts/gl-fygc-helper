#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Check that every dashboard problem links to exactly one documented explanation."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
ui = (root / 'src/www/fygc.js').read_text()
guide = (root / 'docs/troubleshooting.md').read_text()
form = root / '.github/ISSUE_TEMPLATE/fygc-help.yml'
report = '/issues/new?template=' + form.name
url = 'https://github.com/RemoteToHome-io/gl-fygc-helper' + report
assert report in ui and '[report]: ' + url in guide and url in (root / 'README.md').read_text()
walkthrough = 'step-by-step-help-with-chatgpt-or-claude'
assert '## Step-by-step help with ChatGPT or Claude' in guide
for page in (ui, (root / 'README.md').read_text()):
    assert 'docs/troubleshooting.md#' + walkthrough in page
assert url in guide.split('```text', 1)[1].split('```', 1)[0]
fields = re.findall(r'^    id: (\w+)$', form.read_text(), re.M)
assert {'model','firmware','helper','code','problem','diagnostics','status','privacy'} <= set(fields)
assert 'gl-fygc-helper status' in form.read_text()
for field in ('bound', 'mesh', 'hwswitch', 'switch'):
    assert f'`{field}`' in form.read_text()
assert 'entire firmware line' in form.read_text()
readme = (root / 'README.md').read_text()
recovery = readme.split('<a name="manual-settings-recovery"></a>', 1)[1].split('</details>', 1)[0]
assert recovery.index('verify-package') < recovery.index('preferences manual')
assert 'repair warning' in recovery and 'registration' in recovery
def section(code):
    return guide.split(f'## FYGC-{code}\n', 1)[1].split('## FYGC-', 1)[0]
assert '#fygc-101' in section(112) and 'Update FYGC' in section(112) and 'may clear' in section(112)
assert 'refused the operation' in section(204) and '#fygc-204' in section(203)
assert readme.split('<a name="retained-scan">')[0].count('<details>') == readme.split('<a name="retained-scan">')[0].count('</details>')
assert 'System → Software → Installed' in section(204) and 'manual-settings-recovery' in section(301)
assert '/releases/latest' in section(303) and 'do not need to repeat' not in section(303)
codes = re.findall(r"^    (\w+):\['(\d{3})','([^']+)'\]", ui, re.M)
assert {int(n) for _, n, _ in codes} >= {*range(101, 120), *range(201, 210), *range(301, 308)}
for vague in ('keep your backup', 'keep your recovery files', 'keep the recovery files', 'leave lock files alone', 'keep the backup', 'keep the recovery data', 'keep the recovery record'):
    assert vague not in (guide + ui + (root / 'README.md').read_text()).lower(), vague
assert 'gl-fygc-helper ' not in ui[ui.index('const reviewMessage'):ui.index('const problems')]
assert 'For more details and next steps, select Troubleshooting below.' in ui
assert len({name for name, _, _ in codes}) == len({n for _, n, _ in codes}) == len(codes)
assert 'docs/troubleshooting.md#fygc-' in ui
assert re.findall(r'^## FYGC-(\d+)$', guide, re.M) == [n for _, n, _ in codes]
for _, n, title in codes:
    assert '[report]' in guide.split(f'## FYGC-{n}\n', 1)[1].split('## FYGC-', 1)[0], n
    assert f'## FYGC-{n}\n\n**{title}**\n\n' in guide
for url in re.findall(r'\]\(([^)]+)\)', guide):
    if url.startswith('https://'):
        continue
    filename, _, anchor = url.partition('#')
    text = (root / 'docs' / filename).read_text() if filename else guide
    if anchor:
        assert f'<a name="{anchor}"></a>' in text or anchor in [line.lstrip('# ').lower().replace(' ', '-') for line in text.splitlines()
                          if line.startswith('#')], url
assert '../packaging/' not in guide and 'offline-registration.md' not in guide
assert 'contact support' not in (guide + ui).lower()
print(len(codes), 'dashboard codes and troubleshooting links checked')
