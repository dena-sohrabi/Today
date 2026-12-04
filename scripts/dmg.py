#!/usr/bin/env python3
"""Package the built Starlight.app as a read-only, verified drag-to-Applications DMG."""
from pathlib import Path
import hashlib
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
app = root / 'dist' / 'Starlight.app'
output = root / 'dist' / 'Starlight.dmg'
subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
signature = subprocess.run(['codesign', '-dvv', str(app)], capture_output=True, text=True).stderr
if 'Authority=Developer ID Application' in signature:
    signing_note = 'Signed with a Developer ID and notarized by Apple.\n'
else:
    signing_note = ('This local build is ad-hoc signed, not Apple-notarized.\n'
                    'macOS may require approval in System Settings > Privacy & Security.\n')
with tempfile.TemporaryDirectory(prefix='starlight-dmg-') as temp:
    temp = Path(temp)
    staging = temp / 'contents'
    staging.mkdir()
    subprocess.run(['ditto', str(app), str(staging / 'Starlight.app')], check=True)
    (staging / 'Applications').symlink_to('/Applications')
    (staging / 'Read me.txt').write_text(
        'Starlight\n\nDrag Starlight.app onto Applications to install.\n'
        + signing_note + '\n'
        'Notes stay as Markdown in ~/Library/Application Support/Starlight/Notes.\n'
        'Installing the app does not replace or remove notes.\n\n'
        'Click a note in the sidebar to open it; Option-click opens it in a new tab.\n'
        'Command-N: new note. Command-T: new tab. Command-comma: settings.\n'
        'Type /time then Space or Return to insert the current local time.\n', encoding='utf-8')
    subprocess.run(['hdiutil', 'create', '-volname', 'Starlight', '-srcfolder', str(staging),
                    '-format', 'UDZO', '-ov', str(output)], check=True)
    subprocess.run(['hdiutil', 'verify', str(output)], check=True)
    mount = temp / 'mounted'
    mount.mkdir()
    subprocess.run(['hdiutil', 'attach', '-readonly', '-nobrowse', '-mountpoint', str(mount), str(output)], check=True)
    try:
        mounted_app = mount / 'Starlight.app'
        assert (mount / 'Applications').is_symlink()
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(mounted_app)], check=True)
        subprocess.run([str(mounted_app / 'Contents/MacOS/Starlight'), '--smoke-test'], check=True)
        assert (mounted_app / 'Contents/MacOS/Starlight').read_bytes() == (app / 'Contents/MacOS/Starlight').read_bytes()
        print('PASS: mounted DMG contains the tested executable and Applications shortcut')
    finally:
        subprocess.run(['hdiutil', 'detach', str(mount)], check=True)
checksum = hashlib.sha256(output.read_bytes()).hexdigest()
output.with_suffix('.dmg.sha256').write_text(f'{checksum}  {output.name}\n')
download = Path.home() / 'Downloads' / output.name
shutil.copy2(output, download)
assert hashlib.sha256(download.read_bytes()).hexdigest() == checksum
print(f'DMG: {download}\nSHA256: {checksum}\nBytes: {download.stat().st_size}')
