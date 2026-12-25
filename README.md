<div align="center">

<img src="docs/banner.png" alt="Notchlet open in the notch with Claude's weekly and Fable limits next to Codex's weekly limit" width="100%">

<h1>Notchlet</h1>

<p><b>Your agent limits, in the notch.</b><br>
Hover the notch to see how much of your Claude Code, Codex, OpenCode and Antigravity limits is left, and what you used and spent over the past year. It also tells you when a limit passes a mark you set, when an agent is waiting on you, and when a key leaked into a chat.</p>

<p>
<a href="https://github.com/SiebeBaree/Notchlet/actions/workflows/macos.yml"><img src="https://github.com/SiebeBaree/Notchlet/actions/workflows/macos.yml/badge.svg" alt="CI"></a>
<img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14+">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
</p>

</div>

## Install

<a href="https://github.com/SiebeBaree/Notchlet/releases/latest"><img src="https://img.shields.io/badge/Download%20for%20macOS-000000?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS"></a>

Or build it yourself:

```sh
git clone https://github.com/SiebeBaree/Notchlet.git
cd Notchlet/apps/macos
./Scripts/fetch-betterleaks.sh
open Notchlet.xcodeproj
```

macOS 14 or newer. A Mac without a notch gets a virtual one at the top of the screen. Updates arrive through Sparkle: an icon shows up in the notch, nothing pops up.

## Supported agents

<div align="center">
<img src="docs/agents.png" alt="Claude Code, Codex, OpenCode and Antigravity" width="560">
</div>

Notchlet reads the limits from the same endpoints the CLIs read them from, with the login the CLI already has on your Mac. Fetching a limit never spends any of it. Up to three providers show at once, each with all of its accounts. Installed ones are on by default.

| Provider | Signs in with | Limits |
| --- | --- | --- |
| Claude Code | Its keychain item, its credentials file, or Claude Desktop | 5h, weekly, per-model weekly |
| Codex | Its `auth.json` | Whatever your ChatGPT plan gets |
| OpenCode | The key `/connect` saved, or a key you paste | OpenCode Go: 5h, weekly, monthly |
| Antigravity | The `agy` CLI's own login | Weekly per model group, 5h where your tier has one |

Pick the login per provider in its settings page. Anything you paste goes into Notchlet's own keychain item.

Several Claude and Codex accounts show side by side under their provider. Each CLI runs a second account from its own folder (`CLAUDE_CONFIG_DIR=~/.claude-work claude`, `CODEX_HOME=~/.codex-work codex`), and Notchlet finds every signed-in folder in `~/.claude*`, `~/.codex*`, their `~/.config` twins and the ones ccs creates. An account is named after its folder ("work") or the email it signed in with, and gets its own gauges, history, notifications and secret scan. The same login in two folders shows once. A Codex login kept in the keychain is listed but never read, since reading it would prompt for your password.

Adding a provider is one file. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Features

### Usage view

<img src="docs/usage.png" alt="Claude usage per limit" width="440">

One gauge per limit, showing what is left. The tick on the track is where you would be at an even burn. The verdict under it says whether you run out before the reset, and by how much. With two or three providers active each gets one gauge per account. Hover one to unfold its limits, a row per account.

<img src="docs/main-view.png" alt="Choosing the limits on the main view" width="440">

Or choose the gauges yourself, up to eight from any provider. Open Main view in settings, click a limit to add or remove it and drag to reorder.

When a refresh fails, Notchlet looks at the provider's status page and says "Claude is down" if that is why.

### Historic view

<img src="docs/history.png" alt="Cost and tokens for today, 7 days and 30 days, a year of activity and the cost per project" width="440">

Cost and tokens for today, the last 7 days and the last 30 days. A year of activity with each day's models on hover, or the last 30 days of cost per day. Every model with its input and output tokens, or the same table by project. Filter by provider with the chips, or click a gauge in the usage view to jump straight to that provider.

Turn on Count my other Macs in settings on each of your Macs and the view adds them all up through iCloud Drive. "3 Macs" under the models unfolds each Mac's share, under Projects your other Macs are one row, and the PNG says "3 Macs" next to its dates.

### Share view

<img src="docs/share.png" alt="The share window with a usage image and its options" width="640">

The share icon turns the historic view into a PNG. It leads with cost, tokens or your API cost as a multiple of your plan, over today, a week, a month or a year. Add bars or a calendar and the top models, then pick the notch look or the poster in one of three colors. Copy it, save it, share it or drag it out of the window.

### Your 2026

<img src="docs/your-2026.png" alt="The image at the end of Your 2026, with the word Sailor in liquid letters and 4.1 billion tokens in 2026" width="640">

From December 29 the notch asks to play your year. The show takes over the whole screen for a minute and a half with your tokens, top model, projects, biggest day, longest streak, how many agents worked for you at once and what you paid next to what the same tokens cost at API prices. Then it counts how often you said please, thank you and fuck, and tells you what your agents call you. There are nine names, from Tokenmaxxer to Caveman. It ends with an image to copy or save, without amounts or project names. Click Later and it asks once more in January. Update in January and it still asks. The historic view can play it until the end of that month. Apple silicon only.

### Settings

<img src="docs/settings.png" alt="Settings inside the notch" width="440">

Everything lives in the notch, there is no settings window. Providers and their logins, notifications, analytics, updates, the secret scanner, the agent line, counting your other Macs, the display the notch shows on, hiding it in full screen, how often to refresh and a keyboard shortcut that opens it.

### Secret scanning

<img src="docs/secrets.png" alt="A leaked Stripe key found in a Claude chat that is also in git" width="440">

Agents see a lot of keys. Notchlet scans your Claude Code and Codex chats for them on your Mac and opens the notch when it finds one, with the kind of key and enough characters to recognise it. It also says when the same key is in the project's latest commit, and in which file. Ignore it, report a false positive, or follow the link to rotate it.

### Notifications

<img src="docs/alert.png" alt="Claude's 5h limit passed 80%" width="440">

Pick 50, 75, 80, 90 or 100 percent on any limit. When a refresh finds the limit past that mark the notch opens by itself. Once per cycle, and it waits until you are back at the Mac.

<img src="docs/alert-settings.png" alt="A chip per percentage on every limit and a switch per kind of news" width="440">

It also opens for news about a limit that needs no mark, and each kind has a switch:

- A limit that stopped an agent is back, or one reset early.
- Your plan ran out and you are now paying for extra usage.
- A good part of a weekly limit will go unused.
- It is time to use a saved limit reset, or one is about to expire. Notchlet never uses it for you.

### Waiting agents

A line around the notch says that an agent is waiting. Blue means it finished, amber means it is asking you something and red means a limit stopped it.

<img src="docs/wait-input.png" alt="An amber line around the notch while an agent waits for input" width="100%">

Open the notch and the agents are listed above the gauges, with their project and how long they have been waiting. Click one to go to the terminal or editor it runs in.

<img src="docs/waits.png" alt="Three waiting agents listed above the gauges" width="440">

The line goes away when you hover the notch, when you switch back to the terminal or editor that runs the agent, or when the agent gets its next prompt. It never shows when that app is already in front.

## How it works

**The notch.** Notchlet is an AppKit agent app with one borderless panel over the notch and no dock icon. Collapsed, that panel is sized to the notch itself, so moving the mouse anywhere else never reaches the app and costs nothing. Hovering grows the window and the SwiftUI card animates out of the notch shape.

**Limits.** Every provider is one file that names its endpoint, its login options and how to map the response into limits. Claude Code's limits come from the endpoint behind `/usage`, Codex's from the one behind `/status`, OpenCode's from the OpenCode Go usage endpoint. Antigravity's come from `agy usage --json`, because Google's terms forbid other apps from using Antigravity's login. agy is a 300 MB binary, so automatic refreshes run it at most every 10 minutes, and Notchlet passes `--log-file /dev/null`, since agy otherwise writes a log per run and never deletes it. The store polls every 10 minutes while the notch is closed (3 to 30 in settings) and every 60 seconds while it is open, with 30 seconds between attempts and exponential backoff on a 429. After a refresh of Claude Code or Codex failed, it reads the public status page of Anthropic or OpenAI, and never otherwise.

**Logins.** Keychain items are read by spawning `/usr/bin/security`, the same tool the CLIs wrote them with, so macOS never asks for your keychain password. The one token Notchlet ever refreshes is Claude Code's, and only after it expired: it takes Claude Code's own lock files, re-reads, refreshes and writes back exactly as Claude Code does, so a running Claude Code is never signed out. A second Claude account's keychain item is named after a hash of its config folder, as Claude Code names it, and its token is refreshed under that folder's locks. Notchlet never refreshes a Codex token, because OpenAI rejects a refresh token used twice. Once one expired, Notchlet asks `codex app-server` for the limits the way the Codex app does, and Codex renews its own login under its own lock.

**Pace.** The verdict is the average burn since the limit's window started, the same model CodexBar uses. No verdict is given until 8% of the window has passed, so a burst right after a reset does not read as "empty in minutes". Nothing is stored between refreshes.

**History.** Each CLI already logs every request: Claude Code's transcripts, Codex's session rollouts, OpenCode's message database and Antigravity's conversation transcripts. Notchlet rolls those into one row per day, model and project. A project is the git repository the CLI ran in, or the folder when there is none, and its name never leaves the Mac. JSONL logs are read in 256 KiB chunks and remembered by size and modification date, so a re-read only touches the appended bytes. Claude Code deletes transcripts after 30 days, so every finished day is sealed into Notchlet's own archive under Application Support and only today and yesterday are recomputed. Cost is what the same tokens would cost at API prices, from a bundled table; a model the table does not know is named, never priced at zero. Logs are read five seconds after launch, then hourly, on wake, and when the view opens onto data older than a minute.

**Your 2026.** The same read counts a few things in your Claude Code and Codex chats: how many words each prompt has, please, thank you and seven swear words in most of their spellings, prompts after midnight, how often you stopped the agent, how often it said sorry and how many agents worked at the same moment. Only those numbers are kept, per day, and never the text. English only, and a prompt of over 400 words is left out because most of it was pasted. The first read after an update also goes through the prompts in Claude Code's `history.jsonl` and the threads Codex compressed, which betterleaks can open. No model reads your chats for this.

**Other Macs.** Limits already cover every Mac, since they come from the provider's server. History is read from this Mac's logs, so with Count my other Macs on, each Mac writes its daily rows to `iCloud Drive/Notchlet/<id>.json` at the end of the hourly history read and adds up the other Macs' files. A row is a day, a provider, a model, request and token counts and a cost, plus a hash of the signed-in account so another Mac files it under its own folder for that login. The numbers per day behind Your 2026 go along. Prompts, paths, project names, emails and account ids never go in. A row that matches another Mac's to the token, as after Migration Assistant, counts once. iCloud Drive is only end-to-end encrypted with Advanced Data Protection on.

**Share.** The PNG is the same SwiftUI view as the preview, rendered at 2x to 2400 by 1350 pixels. Nothing in it uses a blur or a material because there is no window behind an offscreen render, so every background is a plain gradient.

**Secrets.** [betterleaks](https://github.com/betterleaks/betterleaks) ships inside the app, pinned by version and checksum. It runs at background priority with high confidence only, the first time after the Mac has been idle for two minutes and is cool, then hourly over the files that changed. A finding is stored as a hash of the secret plus its first six and last two characters, so a key pasted in forty chats is one finding and the secret itself is never written down. To say whether it is also in git, Notchlet reads the key from the chat once more and gives it to `git grep` over the latest commit through stdin, then stores only the file name. A project in Documents, Desktop, Downloads or iCloud Drive waits for you to click, because macOS asks for permission there. Placeholders, bare variable names and expired JWTs are dropped. The scanner never checks a key against anyone's API. Apple silicon only, since the binary is arm64.

**Notifications.** A rule is a provider, a limit and a percentage. Rules and the news about a limit are checked on every successful refresh the store already does, and each fires once per cycle, keyed by the limit's reset time. Rules and unacknowledged notifications persist, so a relaunch neither loses nor repeats one. The notch opens for twelve seconds, deferred until your next mouse move if you were away.

**The line.** Notchlet writes a two-line shell script to `~/.notchlet/hook` and registers it in each CLI's own hook config: `~/.claude/settings.json` (and every other Claude account's), `~/.codex/hooks.json` (and every other Codex account's) and an OpenCode plugin file. The script pipes the hook payload into a Unix socket with `nc`. Notchlet works out which terminal or editor launched the agent from the bundle id macOS puts in every GUI-launched process's environment, and clears the line when that app comes to the front. Codex has no hook for a turn that a limit stopped, so the red line is Claude Code only. Turning the setting off removes exactly those hook entries. The line is a stroked `CAShapeLayer` with a Core Animation fade, so the collapsed notch keeps its zero CPU.

**Analytics and updates.** Anonymous PostHog events, a random id and things like "the notch was opened". The complete list of what goes to PostHog is one file, [`AnalyticsEvent.swift`](Notchlet/Analytics/AnalyticsEvent.swift). Usage numbers, credentials and findings are never in it. One toggle turns it off, and builds from source send nothing. Updates come from Sparkle over a signed appcast on GitHub Pages.

## License

[MIT](LICENSE)
