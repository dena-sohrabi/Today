#!/usr/bin/env python3
"""Build an ad-hoc signed, local Starlight.app. Does not install or launch it."""
from pathlib import Path
import argparse
import plistlib
import hashlib
import shutil
import subprocess

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--debug', action='store_true')
args = parser.parse_args()
configuration = 'debug' if args.debug else 'release'
subprocess.run(['swift', 'build', '--scratch-path', '.build-bundle', '-c', configuration], cwd=root, check=True)
bin_dir = Path(subprocess.check_output(['swift', 'build', '--scratch-path', '.build-bundle', '-c', configuration, '--show-bin-path'], cwd=root, text=True).strip())
app = root / 'dist' / 'Starlight.app'
contents = app / 'Contents'
(contents / 'MacOS').mkdir(parents=True, exist_ok=True)
resources = contents / 'Resources'
resources.mkdir(exist_ok=True)
# Ship the local task bridge with the app as well as the development checkout.
shutil.copy2(root / 'scripts' / 'starlight_tasks.py', resources / 'starlight_tasks.py')
shutil.copy2(bin_dir / 'Starlight', contents / 'MacOS' / 'Starlight')
for bundle in bin_dir.glob('*.bundle'):
    shutil.copytree(bundle, resources / bundle.name, dirs_exist_ok=True)
info = {
    'CFBundleExecutable': 'Starlight', 'CFBundleIdentifier': 'app.starlight.notes',
    'CFBundleName': 'Starlight', 'CFBundleDisplayName': 'Starlight',
    'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': '0.1.0',
    'CFBundleVersion': '1', 'LSMinimumSystemVersion': '14.0',
    'NSHighResolutionCapable': True,
    'NSPrincipalClass': 'NSApplication',
    'LSApplicationCategoryType': 'public.app-category.productivity'
}
fonts = root / 'assets' / 'Fonts'
if fonts.exists():
    shutil.copytree(fonts, resources / 'Fonts', dirs_exist_ok=True)
icon = root / 'assets' / 'Starlight.icns'
if icon.exists():
    icon_name = 'Starlight-' + hashlib.sha256(icon.read_bytes()).hexdigest()[:12] + '.icns'
    # Earlier builds' icons would otherwise pile up inside the bundle.
    for stale in resources.glob('*.icns'):
        stale.unlink()
    shutil.copy2(icon, resources / icon_name)
    info['CFBundleIconFile'] = icon_name
with (contents / 'Info.plist').open('wb') as f:
    plistlib.dump(info, f)
license_file = root / 'Vendor' / 'swift-markdown-engine' / 'LICENSE'
if license_file.exists():
    shutil.copy2(license_file, resources / 'MarkdownEngine-LICENSE.txt')
subprocess.run(['codesign', '--force', '--deep', '--sign', '-', str(app)], check=True)
subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
print(app)
