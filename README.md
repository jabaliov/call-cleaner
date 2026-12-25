<div align="center">

<img src="docs/images/icon.png" width="128" alt="Call Cleaner icon">

# Call Cleaner

### Know who to call next.

Your call list, down to the people you still need to talk to.<br>
Call Cleaner is a free Mac app that clears the calls you're done with, on your Mac and iPhone.

[![Build](https://github.com/jabaliov/call-cleaner/actions/workflows/ci.yml/badge.svg)](https://github.com/jabaliov/call-cleaner/actions/workflows/ci.yml)
[![CodeQL](https://github.com/jabaliov/call-cleaner/actions/workflows/codeql.yml/badge.svg)](https://github.com/jabaliov/call-cleaner/actions/workflows/codeql.yml)
[![Release](https://img.shields.io/github/v/release/jabaliov/call-cleaner)](https://github.com/jabaliov/call-cleaner/releases/latest)
![macOS 26 or later](https://img.shields.io/badge/macOS-26%20or%20later-black?logo=apple)
[![MIT license](https://img.shields.io/badge/license-MIT-green)](LICENSE)

[**Download**](https://github.com/jabaliov/call-cleaner/releases/latest/download/CallCleaner.zip) · [Why it's different](#why-its-different) · [Install](#install) · [How it works](#how-it-works) · [Limits](#what-it-cant-do) · [Privacy](PRIVACY.md)

<img src="docs/images/hero.png" width="860" alt="Call Cleaner with one setting for everyone in Contacts and a short Custom list of sample people">

</div>

## One look, and you know

Someone called while you were busy. You called someone who didn't pick up. A day later both are buried under calls you've already dealt with.

Call Cleaner turns the list back into something useful. **Talked? Those calls are cleared. Still waiting? They stay.**

<div align="center">
<img src="docs/images/call-list.png" width="860" alt="Illustration. A call list with eight calls and five people. With Call Cleaner, only the three people you still need to talk to are left">
</div>

## Why it's different

**It knows when you've talked.** Phone's list doesn't say whether a call you made was answered. Call Cleaner checks the call's details. If nobody answered, the call stays as a reminder. Once you talk, that call and everything before it are cleared, whoever called.

**One choice covers everyone.** Pick what stays once, and it applies to all your contacts, including people you add later. There's no list to build or keep up to date.

**Exceptions are easy.** Keep every call with a client. Delete every call from a number you don't want to see. Add them to **Custom** and their setting always wins.

**When in doubt, it keeps the call.** Nothing is deleted until you choose, and you see how many calls match before the first cleanup. Calls stay for a day first, unless you change that. If two contacts share a name, their calls stay and the app tells you why.

**Your calls are your business.** No account, no tracking, no server. Names and numbers never leave your Mac, and the code is open for anyone to check.

### Also inside

- **Delete Calls Once:** clear every call with someone, without adding them to a list
- **Discreet:** lock the window with Touch ID, hide names, and use a plain menu bar icon
- **Schedule:** clean only during the hours you choose
- **Shortcuts and Siri:** Clean Now, Set Automatic Cleanup, and Get Cleanup Status

### What stays?

| Setting | What it does |
|---|---|
| **Keep Missed Calls** | Shows who you still need to talk to. Once you talk, that call and everything before it are cleared |
| **Keep Missed Calls for a Day** | The same, but old missed calls are cleared too |
| **Keep All Calls** | Nothing is deleted |
| **Delete All Calls** | Missed calls are deleted too |

Numbers that aren't in your contacts have their own setting. It starts with Keep All Calls.

Deleted calls also disappear from your iPhone, because iCloud keeps the two lists the same.

| One question to start | Discreet mode | Touch ID lock |
|:---:|:---:|:---:|
| <img src="docs/images/setup.png" width="270" alt="Setup screen that asks what should stay in the call list"> | <img src="docs/images/discreet.png" width="270" alt="List with names and numbers hidden"> | <img src="docs/images/locked.png" width="270" alt="Locked window with an Unlock button"> |

<sub>All names and numbers in these pictures are made up.</sub>

## Install

You need a Mac with **macOS 26 or later**, and an iPhone that uses the same Apple Account.

### Quick way

Paste this into Terminal. It downloads the latest release, checks it, and puts it in Applications.

```bash
curl -fsSL https://raw.githubusercontent.com/jabaliov/call-cleaner/main/scripts/install.sh | bash
```

You can [read the script](scripts/install.sh) first. It's short.

### By hand

1. [Download CallCleaner.zip](https://github.com/jabaliov/call-cleaner/releases/latest/download/CallCleaner.zip) and open it.
2. Move **Call Cleaner** to your **Applications** folder and open it.
3. macOS says it can't check the app, because it isn't notarized by Apple. Click **Done**.
4. Open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**.

### First run

The app walks you through two permissions, then asks what should stay in your call list:

| Permission | Why |
|---|---|
| **Accessibility** (required) | To press Delete in the Phone app for you |
| **Contacts** (recommended) | Phone shows names, so the app checks which number a name belongs to |

## How it works

macOS protects the call history database, and Call Cleaner doesn't try to get around that. It uses the Phone app the way you would: it finds the row and uses the row's own Delete action, in the background. Phone's list doesn't say whether a call you made was answered, so the app selects that call and reads its details. Selecting a call never dials.

```mermaid
flowchart LR
    B[Call reaches<br>your Mac] --> C{Does your<br>setting keep it?}
    C -- No --> E[Deleted in Phone,<br>then iCloud updates<br>your iPhone]
    C -- Yes --> D[Left alone]
```

## What it can't do

| Call | What happens |
|---|---|
| Rings on your Mac | Can be deleted within seconds, or later if you choose a delay |
| Made or answered away from your Mac | Can be deleted once iCloud brings it to your Mac. This can take an hour or so |
| WhatsApp, Snapchat, and similar apps | **Not deleted.** In testing, these calls stayed on the iPhone and never reached the Mac |

- Your Mac must be on and awake. The app does nothing on an iPhone by itself.
- Deleting is permanent. There is no undo.
- A call answered by voicemail may count as answered.
- Your phone company still has its own records.

> [!TIP]
> To keep WhatsApp or Snapchat calls out of the iPhone call list, touch and hold the app's icon and choose **Require Face ID**. [Apple says](https://support.apple.com/guide/iphone/lock-or-hide-an-app-iph00f208d05/ios) information from a locked app doesn't appear in call history.

## Questions

<details>
<summary><b>Is it safe?</b></summary>

The code is open, small, and has no third-party libraries. It only presses a control whose label is exactly on its Delete list, and it checks the row again just before. See [SECURITY.md](SECURITY.md).
</details>

<details>
<summary><b>Why does macOS warn me?</b></summary>

Notarization needs a paid Apple developer account, which this free project doesn't have. Every release has a checksum and the same signature, so you can [check it yourself](SECURITY.md#check-a-download).
</details>

<details>
<summary><b>Why isn't it in the App Store?</b></summary>

Store apps run in a sandbox that doesn't let them control other apps.
</details>

<details>
<summary><b>It stopped deleting calls</b></summary>

Open **Settings > Permissions** and click **Check** next to Phone app. If a macOS update changed Phone, click **Copy Report** and [open an issue](https://github.com/jabaliov/call-cleaner/issues/new/choose). The report hides names and numbers.
</details>

<details>
<summary><b>How do I remove it?</b></summary>

Quit the app and move it to the Trash. To remove its settings too:

```bash
defaults delete io.github.jabaliov.callcleaner; rm -rf ~/Library/Logs/CallCleaner
```
</details>

## Build it yourself

You need Xcode 26 or later. There is nothing else to install.

```bash
git clone https://github.com/jabaliov/call-cleaner.git
cd call-cleaner
./scripts/test.sh
./scripts/build.sh --install
```

Run the app with `--demo main` to try the interface with sample data. It never touches Phone or Contacts. See [CONTRIBUTING.md](CONTRIBUTING.md).

Using an AI assistant? Point it at [AGENTS.md](AGENTS.md).

## Made by

**Mohammed Jabali** ([@jabaliov](https://github.com/jabaliov)) makes small, useful tools and some interesting games.

- [Hazzer Al Kalima](https://github.com/jabaliov/hazzer-al-kalima): an accessible Arabic word puzzle
- [Rejje Al Laqta](https://github.com/jabaliov/rejje-al-laqta): a daily Arabic puzzle game
- [Sharaeh](https://github.com/jabaliov/sharaeh): splits long images into slices, right in your browser

If Call Cleaner helps you, a star helps other people find it.

## License

[MIT](LICENSE). Use it, change it, share it, or sell it.

<sub>Call Cleaner is an independent project. It isn't made or endorsed by Apple. iPhone, Mac, macOS, and Siri are trademarks of Apple Inc.</sub>
