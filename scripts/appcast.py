#!/usr/bin/env python3
"""Add one release to Today's Sparkle appcast.

Reads the previous appcast (if any), drops any item with the same build number,
puts the new release first and writes the result. The EdDSA signature comes
from Sparkle's `sign_update`, whose output looks like:
    sparkle:edSignature="…" length="123"
"""
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path
import argparse
import html
import re
import xml.etree.ElementTree as ET

SPARKLE = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
ET.register_namespace('sparkle', SPARKLE)


def sparkle(tag: str) -> str:
    return f'{{{SPARKLE}}}{tag}'


parser = argparse.ArgumentParser()
parser.add_argument('--version', required=True, help='CFBundleShortVersionString')
parser.add_argument('--build', required=True, help='CFBundleVersion')
parser.add_argument('--url', required=True, help='download URL of the update archive')
parser.add_argument('--signature', required=True, help='output of sign_update')
parser.add_argument('--release-page', default='', help='web page for this release')
parser.add_argument('--notes-file', help='plain-text or Markdown release notes')
parser.add_argument('--min-os', default='14.0')
parser.add_argument('--existing', help='previous appcast.xml, if there is one')
parser.add_argument('--output', required=True)
args = parser.parse_args()

match = re.search(r'sparkle:edSignature="([^"]+)"\s+length="(\d+)"', args.signature)
if not match:
    raise SystemExit(f'Unrecognised sign_update output: {args.signature!r}')
ed_signature, length = match.groups()

existing = Path(args.existing) if args.existing else None
if existing and existing.exists() and existing.stat().st_size:
    rss = ET.parse(existing).getroot()
    channel = rss.find('channel')
else:
    rss = ET.Element('rss', {'version': '2.0'})
    channel = ET.SubElement(rss, 'channel')
    ET.SubElement(channel, 'language').text = 'en'
# Set on every release, so a feed carried over from an older app name is renamed too.
for tag, text in [('title', 'Today'), ('description', 'Today updates')]:
    (channel.find(tag) if channel.find(tag) is not None else ET.SubElement(channel, tag)).text = text

for item in channel.findall('item'):
    if item.findtext(sparkle('version')) == args.build:
        channel.remove(item)

item = ET.Element('item')
ET.SubElement(item, 'title').text = f'Today {args.version}'
ET.SubElement(item, 'pubDate').text = format_datetime(datetime.now(timezone.utc))
ET.SubElement(item, sparkle('version')).text = args.build
ET.SubElement(item, sparkle('shortVersionString')).text = args.version
ET.SubElement(item, sparkle('minimumSystemVersion')).text = args.min_os
if args.release_page:
    ET.SubElement(item, 'link').text = args.release_page
notes = Path(args.notes_file).read_text(encoding='utf-8').strip() if args.notes_file else ''
if notes:
    # Sparkle renders the description as HTML; keep the notes' line breaks.
    paragraphs = [html.escape(p).replace('\n', '<br>') for p in re.split(r'\n\s*\n', notes)]
    ET.SubElement(item, 'description').text = ''.join(f'<p>{p}</p>' for p in paragraphs)
ET.SubElement(item, 'enclosure', {
    'url': args.url,
    'length': length,
    'type': 'application/octet-stream',
    sparkle('edSignature'): ed_signature,
})

# New releases go above the older items, after the channel's own fields.
first_item = next((i for i, child in enumerate(channel) if child.tag == 'item'), len(channel))
channel.insert(first_item, item)
ET.indent(rss)
ET.ElementTree(rss).write(args.output, encoding='utf-8', xml_declaration=True)
print(f'{args.output}: Today {args.version} ({args.build}), {len(channel.findall("item"))} release(s)')
