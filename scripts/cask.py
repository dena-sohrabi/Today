#!/usr/bin/env python3
"""Print Today's Homebrew cask for one release.

The release workflow writes this to Casks/today-notes.rb in the
<owner>/homebrew-tap repository, so people can install with
    brew install --cask <owner>/tap/today-notes
"""
import argparse
import re

parser = argparse.ArgumentParser()
parser.add_argument('--version', required=True, help='release version, like 0.2.0')
parser.add_argument('--sha256', required=True, help='SHA-256 of Today.dmg')
parser.add_argument('--repo', required=True, help='GitHub owner/name of the app repository')
args = parser.parse_args()

if not re.fullmatch(r'\d+\.\d+\.\d+', args.version):
    parser.error('version must look like 1.2.3')
if not re.fullmatch(r'[0-9a-f]{64}', args.sha256):
    parser.error('sha256 must be 64 lowercase hex digits')
if not re.fullmatch(r'[\w.-]+/[\w.-]+', args.repo):
    parser.error('repo must look like owner/name')

# Notes live in ~/Library/Application Support/Starlight; zap never touches them.
print(f'''cask "today-notes" do
  version "{args.version}"
  sha256 "{args.sha256}"

  url "https://github.com/{args.repo}/releases/download/v#{{version}}/Today.dmg"
  name "Today"
  desc "Native Markdown notebook with daily notes and tabs"
  homepage "https://github.com/{args.repo}"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Today Notes.app"

  zap trash: [
    "~/Library/Caches/app.starlight.notes",
    "~/Library/HTTPStorages/app.starlight.notes",
    "~/Library/Preferences/app.starlight.notes.plist",
  ]
end''')
