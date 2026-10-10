#!/usr/bin/env python3
"""Ensure a changed icon receives a new resource identity, not stale macOS cache."""
from pathlib import Path
import hashlib
import plistlib
root = Path(__file__).resolve().parents[1]
contents = root / 'dist/Starlight.app/Contents'
info = plistlib.loads((contents / 'Info.plist').read_bytes())
source = (root / 'assets/Starlight.icns').read_bytes()
expected = 'Starlight-' + hashlib.sha256(source).hexdigest()[:12] + '.icns'
assert info['CFBundleIconFile'] == expected, 'Icon resource name must change with image content to invalidate stale macOS caches'
assert (contents / 'Resources' / expected).read_bytes() == source
print('PASS: content-versioned icon resource matches the supplied artwork')
