# Today

Formerly Starlight. A small native Mac notebook inspired by Antinote. A translucent window, a Markdown editor, a note sidebar, and tabs. No cloud note sync, database, analytics, or AI features. Inline task discussions are optional and created only when you click +.

## Install

```sh
brew install --cask dena-sohrabi/tap/today-notes
```

Or download `Today.dmg` from the [latest release](https://github.com/dena-sohrabi/Today/releases/latest). It installs as `Today Notes.app`, so it doesn't collide with other apps named Today. Requires macOS 14 or newer. Today updates itself; Homebrew leaves updates to it.

Coming from Starlight? Update as usual (**Starlight → Check for Updates…**). Your notes, settings and window layout carry over. Homebrew users get moved from the `starlight` cask to `today-notes` on the next `brew update`.

## Everyday use

- Opens today's daily note.
- The sidebar shares the window's glass, with the active note in a glass lozenge: New Note, then Today, your notes, and earlier daily notes in one list. Click a note to show it in the current tab; **Option-click** (or right-click → Open in New Tab) opens it in a new tab. Right-click a note to rename it or move it to the Trash. Drag the sidebar's edge to resize it, drag it shut to hide it, and drag from the window's left edge or press **⌃⌘S** to bring it back.
- The tab strip appears only when more than one tab is open. **⌘T** opens a new note in a new tab, **⌘N** in the current one. Edit a note's title above the Markdown body; press Return or leave the title field to rename the Markdown file. The body autosaves as you type. **⌘W** closes the active tab.
- A new note appears at the top of the sidebar, above Today. If you leave it without writing anything or changing its Untitled title, it is removed again.
- **⌘1**–**⌘9** jump to a tab; **⇧⌘]** and **⇧⌘[** step through them. Open tabs come back the next time you launch.
- Persian and Arabic text is drawn in Dana (or IRANSansX, IRANYekanX, Vazirmatn) when one of them is installed, since monospaced fonts have no Persian letters.
- **Settings (⌘,)** has a Glass-to-Solid slider for the window background.
- Write `[[A note]]` to link a note. Missing targets can be created from the inline picker.
- Write `# new note` to bring up note suggestions and insert a wiki link. Escape leaves the Markdown source alone, so headings still work.
- Edits autosave to ordinary UTF-8 Markdown files.
- Hover over a task's circle to reveal a small **+** just before it. Click to create its Inline discussion. Once its thread link is saved, the control changes to the **arrow.up.forward.app** SF Symbol (Open) and reopens that same discussion. Creating or opening a thread does not authorize Ataraxia to execute the task; explicitly call her with a request to start. A task captured from a 🔨 reaction creates its own private thread with Ataraxia and forwards the linked original message into it; it does not create a reply thread on that message. Other tasks get private threads with Ataraxia. The discussion link is saved on that Markdown task line, so later clicks reopen it rather than duplicating threads. This requires Dena's existing Inline CLI login (`~/.local/bin/inline`); it never uses the bot token.

## Your files

Default location (outside iCloud's Desktop and Documents folders). The folder and lock file keep their names from when the app was called Starlight. Agents read and update tasks through the local bridge `scripts/today_tasks.py`, which shares the `.starlight.lock` file with the app.

```text
~/Library/Application Support/Starlight/Notes/
├── Daily/
│   └── 2026-09-27.md
└── A note.md
```

No hidden document database. Named notes live at the folder root and daily notes in `Daily/`. The local folder can be backed up normally with Time Machine. Notes are not encrypted. Today does not sync notes to the cloud; clicking a task's + explicitly creates a discussion in Inline, sending the task title and, for linked tasks, forwarding the original Inline message into the new thread.

For development or testing, `TODAY_NOTES_DIR=/some/local/folder` selects an isolated folder. Existing Markdown files are indexed. If an open file changes outside Today, conflicting saves are rejected instead of silently erasing the external edit. Copy the editor text before reopening a conflicting note.

## Build

Requires macOS 14 or newer and Xcode/Swift command-line tools. Built and tested on Apple Silicon with Xcode 27.

```sh
git submodule update --init --recursive
python3 scripts/bundle.py
open "dist/Today Notes.app"
```

`bundle.py` creates an ad-hoc signed development app with [Sparkle](https://sparkle-project.org) embedded. It does not install it or claim Apple notarization. Copy `dist/Today Notes.app` to your Applications folder if desired. Local builds have no update feed, so they never check for updates.

## Releasing updates

Releases are built by `.github/workflows/release.yml` when a version tag is pushed. The tag message becomes the release notes shown in the update dialog:

```sh
git tag -a v0.2.0 -m "What changed"
git push origin v0.2.0
```

The workflow tests, builds and signs the app, then publishes `Today.dmg` (first installs), `Today-<version>.zip` (the Sparkle update) and `appcast.xml` as a GitHub release. Installed copies check `https://github.com/<owner>/<repo>/releases/latest/download/appcast.xml` daily and offer **Today → Check for Updates…**. The build number is the commit count, so every release from `main` is newer than the last.

Updates are signed with an EdDSA key kept in the login keychain under the `starlight` account; its public half is `SPARKLE_PUBLIC_KEY` in `scripts/bundle.py`. Back the private key up (Sparkle's `generate_keys --account starlight -x <file>`), because installed copies only accept updates signed with it. Repository secrets:

- `SPARKLE_PRIVATE_KEY` (required): the exported private key.
- `APPLE_CERTIFICATE_P12`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_ID`, `APPLE_APP_PASSWORD`, `APPLE_TEAM_ID` (optional): Developer ID signing and notarization. Without them, releases are ad-hoc signed and macOS asks people to approve the first install in Privacy & Security.
- `HOMEBREW_TAP_DEPLOY_KEY` (optional): private half of an SSH deploy key with write access to `dena-sohrabi/homebrew-tap` only. After each release the workflow writes `Casks/today-notes.rb` there with the new version and DMG checksum (`scripts/cask.py`). Without it, the cask is left alone.

The editor is the real [nodes-app/swift-markdown-engine](https://github.com/nodes-app/swift-markdown-engine), pinned as a Git submodule. Only its `MarkdownEngine` product is linked. Remote image loading is disabled. Building may fetch the upstream package's optional dependency manifests; the installed app does not need a network connection.

## Verification

```sh
python3 scripts/test.py
swift build
```

The runner exercises local file persistence, daily-note reuse, title validation, external-edit protection, Unicode Markdown files, picker navigation, hash triggers, document switching, tab restoring, moving notes to the Trash, and stale editor callbacks. It uses temporary note folders, not your actual notes.

## Project layout

- `Sources/TodayCore`: local Markdown storage
- `Sources/TodayApp`: native window, MarkdownEngine integration, sidebar, tabs, settings
- `Tests`: storage and UI-model regression checks
- `scripts/bundle.py`: app packaging and signing
- `scripts/appcast.py`: adds a release to the Sparkle appcast
- `scripts/icon.swift`: builds `assets/Today.iconset` from `assets/Today-icon-source.png` (then `iconutil -c icns assets/Today.iconset -o assets/Today.icns`)
- `assets/Fonts`: optional app typeface files (Paper Mono); without them the system monospaced font is used
- `Vendor/swift-markdown-engine`: upstream Apache-2.0 Markdown editor

This is a small first version, deliberately without tags, folders UI, attachments, cloud sync, or a settings maze: one slider.
