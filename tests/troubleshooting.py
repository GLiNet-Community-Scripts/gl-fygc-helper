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
privacy = 'This may be your WAN IP even when a VPN is active.'
assert readme.replace('\n', ' ').count(privacy) == 2 and privacy in ui
recovery = readme.split('<a name="manual-settings-recovery"></a>', 1)[1].split('</details>', 1)[0]
assert recovery.index('verify-package') < recovery.index('preferences manual')
assert 'repair warning' in recovery and 'registration' in recovery
def section(code):
    return guide.split(f'## FYGC-{code}\n', 1)[1].split('## FYGC-', 1)[0]
assert '#fygc-101' in section(112) and 'Update FYGC' in section(112) and 'may clear' in section(112)
for number in (102, 103):
    assert 'different FYGC version' in section(number) and '[report]' in section(number)
assert 'startup script' in section(110) and '#fygc-110' in section(305)
assert 'Repair permissions and reapply' in section(120) and '[report]' in section(120)
assert 'refresh-cache' in section(305) and 'Recorded FYGC' in section(102)
assert 'Do not downgrade' in section(103) and 'APK registration' in section(120)
assert 'cannot replace an outdated cache' in section(305)
assert 'docs/troubleshooting.md#restoring-startup-defaults' in ui
assert '## Restoring startup defaults' in guide and '#pending-checkpoint' in section(103)
assert 'docs/troubleshooting.md#pending-checkpoint' in ui
assert '#pending-checkpoint' in section(121) and 'FYGC_TEST_CACHE_ONLY=1' in (root / 'packaging/README.md').read_text()
assert 'FYGC-103 for a pending startup-link choice' in (root / 'packaging/README.md').read_text()
assert 'Startup does not retry this refusal' in (root / 'packaging/README.md').read_text()
assert all('#pending-checkpoint' in section(n) for n in (110, 305))
assert 'offline cache repair and package registration repair' in guide
assert 'turning on daily checks' in guide and 'gl-fygc-helper preferences manual' in guide
assert (root / 'packaging/README.md').read_text().count('no recovery file is pending') == 2
assert 'WOULD discard unpublished checkpoint' in guide and '## Pending checkpoint' in guide
assert '## Recovery after a firmware change' in (root / 'packaging/README.md').read_text()
flint = section(202).replace('\n', ' ')
for detail in ('GL-BE9300', 'opkg (IPK)', 'Applications → Plug-ins', 'LuCI or SSH',
               '../README.md#install-ipk', "Don't uninstall", 'confirm it shows v1.0.8 or later'):
    assert detail in flint, detail
assert 'refused the operation' in section(204) and '#fygc-204' in section(203)
assert readme.split('<a name="retained-scan">')[0].count('<details>') == readme.split('<a name="retained-scan">')[0].count('</details>')
assert 'System → Software → Installed' in section(204) and 'manual-settings-recovery' in section(301)
assert '/releases/latest' in section(303) and 'do not need to repeat' not in section(303)
codes = re.findall(r"^    (\w+):\['(\d{3})','([^']+)'\]", ui, re.M)
assert {int(n) for _, n, _ in codes} >= {*range(101, 122), *range(201, 210), *range(301, 308)}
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
