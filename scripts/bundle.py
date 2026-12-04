#!/usr/bin/env python3
"""Build Today Notes.app with Sparkle embedded. Does not install or launch it.

Ad-hoc signed by default. Release builds (CI) pass a version, build number,
Sparkle feed URL and Developer ID identity; see .github/workflows/release.yml.
"""
from pathlib import Path
import argparse
import plistlib
import hashlib
import shutil
import os
import subprocess

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--debug', action='store_true')
parser.add_argument('--version', default=os.environ.get('TODAY_VERSION', '0.1.0'),
                    help='CFBundleShortVersionString, e.g. 0.2.0')
parser.add_argument('--build', default=os.environ.get('TODAY_BUILD', '1'),
                    help='CFBundleVersion; must increase with every release for Sparkle')
parser.add_argument('--feed-url', default=os.environ.get('TODAY_FEED_URL', ''),
                    help='Sparkle appcast URL; without it the built-in updater stays off')
parser.add_argument('--sign', default=os.environ.get('TODAY_SIGN_IDENTITY', '-'),
                    help='codesign identity; "-" for ad-hoc')
args = parser.parse_args()
# Public half of the EdDSA key in the login keychain (generate_keys --account starlight).
SPARKLE_PUBLIC_KEY = 'sDEveUHy0fOqpERQRr8AywffSk1ZfEU0/v4Z8MNPDO4='

configuration = 'debug' if args.debug else 'release'
subprocess.run(['swift', 'build', '--scratch-path', '.build-bundle', '-c', configuration], cwd=root, check=True)
bin_dir = Path(subprocess.check_output(['swift', 'build', '--scratch-path', '.build-bundle', '-c', configuration, '--show-bin-path'], cwd=root, text=True).strip())
app = root / 'dist' / 'Today Notes.app'
contents = app / 'Contents'
(contents / 'MacOS').mkdir(parents=True, exist_ok=True)
resources = contents / 'Resources'
resources.mkdir(exist_ok=True)
# Ship the local task bridge with the app as well as the development checkout.
shutil.copy2(root / 'scripts' / 'today_tasks.py', resources / 'today_tasks.py')
shutil.copy2(bin_dir / 'Today', contents / 'MacOS' / 'Today')
frameworks = contents / 'Frameworks'
shutil.rmtree(frameworks, ignore_errors=True)
frameworks.mkdir()
sparkle = frameworks / 'Sparkle.framework'
# SwiftPM normally copies the binary framework next to the executable; fall back
# to the resolved xcframework if this toolchain leaves it in the artifacts folder.
built = bin_dir / 'Sparkle.framework'
if not built.exists():
    built = next((root / '.build-bundle' / 'artifacts').glob('**/Sparkle.xcframework/macos-*/Sparkle.framework'), None)
    if built is None:
        raise RuntimeError('Cannot locate the built Sparkle.framework')
# ditto keeps the framework's Versions/Current symlinks intact.
subprocess.run(['ditto', str(built), str(sparkle)], check=True)
for bundle in bin_dir.glob('*.bundle'):
    shutil.copytree(bundle, resources / bundle.name, dirs_exist_ok=True)
info = {
    # The identifier predates the rename from Starlight; changing it would orphan settings and updates.
    'CFBundleExecutable': 'Today', 'CFBundleIdentifier': 'app.starlight.notes',
    'CFBundleName': 'Today', 'CFBundleDisplayName': 'Today',
    'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': args.version,
    'CFBundleVersion': args.build, 'LSMinimumSystemVersion': '14.0',
    'NSHighResolutionCapable': True,
    'NSPrincipalClass': 'NSApplication',
    'LSApplicationCategoryType': 'public.app-category.productivity',
    'SUPublicEDKey': SPARKLE_PUBLIC_KEY,
    'SUEnableAutomaticChecks': True,
}
if args.feed_url:
    info['SUFeedURL'] = args.feed_url
fonts = root / 'assets' / 'Fonts'
if fonts.exists():
    shutil.copytree(fonts, resources / 'Fonts', dirs_exist_ok=True)
icon = root / 'assets' / 'Today.icns'
if icon.exists():
    icon_name = 'Today-' + hashlib.sha256(icon.read_bytes()).hexdigest()[:12] + '.icns'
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
# Sign inside-out (Sparkle's helpers, the framework, then the app) rather than
# with --deep, which Apple and Sparkle advise against for distributed apps.
sign = ['codesign', '--force', '--sign', args.sign]
if args.sign != '-':
    # Notarization requires the hardened runtime and a secure timestamp.
    sign += ['--options', 'runtime', '--timestamp']
sparkle_version = sparkle / 'Versions' / 'Current'
for helper in [*sorted((sparkle_version / 'XPCServices').glob('*.xpc')),
               sparkle_version / 'Autoupdate', sparkle_version / 'Updater.app']:
    if helper.exists():
        # Downloader.xpc carries entitlements Sparkle needs to keep.
        subprocess.run(sign + ['--preserve-metadata=entitlements', str(helper)], check=True)
subprocess.run(sign + [str(sparkle)], check=True)
subprocess.run(sign + [str(app)], check=True)
subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
print(app)
