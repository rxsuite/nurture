# Nurture

A Mac app for dictation and for keeping an eye on Claude Code from the notch. Early, personal project; not affiliated with any other product.

- Hold Control to talk; the words land where your cursor is. Speech is transcribed on your Mac.
- Hold Control + Option to ask, or to rewrite selected text. Answers can be read aloud.
- Optional lyrics for the song playing, from lrclib.net (off by default; sends the title and artist).
- Claude Code sessions show in the notch, and you can answer their questions there.
- Optional: mail and calendar, Vercel, Supabase, Cloudflare, Stripe, GitHub.

## Needs
macOS 26 or later, Apple silicon with Apple Intelligence for the clean-up and assistant, and Xcode.

## Download
[Latest release](https://github.com/rxsuite/nurture/releases/latest), notarised by Apple. It includes Node.js, GitHub CLI, Stripe CLI, Vercel CLI and Wrangler, each under its own licence.

## Build
```sh
./build.sh
open dist/Nurture.app
```
Allow Microphone and Accessibility when asked.

## Read before using
- **The assistant acts without asking.** It can send email, add events and redeploy a Vercel project from what it hears. A misheard word can do the wrong thing.
- **Fan control (experimental, off by default)** installs a helper with admin rights and uses undocumented hardware controls. A low speed under load can overheat the Mac.
- **Agents → Connect edits `~/.claude/settings.json`** (a backup is made). With it on, Claude Code waits up to two minutes for you to answer in Nurture.
- Connected services are reached with your own sign-ins. No warranty; use at your own risk.

## Licence
Copyright (C) 2026 rxsuite. Free software under the GNU General Public License, version 3 only; see [LICENSE](LICENSE). It comes with no warranty.
