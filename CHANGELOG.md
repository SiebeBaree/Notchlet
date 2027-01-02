# Changelog

## 1.1.4

- Fix security holes in the secret scanner. betterleaks 2.0.3 replaces a
  version built on libraries with published vulnerabilities. One of them let a
  tampered compressed Codex chat crash a scan. The secret scanner reads your
  chats once more with its new rules, which also find Claude login tokens.

## 1.1.3

- Fix security holes in the updater and the secret scanner. Sparkle 2.11.2 and
  betterleaks 1.10.1 replace versions with published vulnerabilities. Notchlet
  now also refuses updates that come as an installer package, because it only
  ships disk images. The secret scanner reads your chats once more with its
  new rules.
- Add Hy4.1 Flash pricing. The historic view uses it when OpenCode Go runs the
  model without reporting a cost.

## 1.1.2

- Add Kimi K3.2 Flash, SubQ Savant 1.4 and SubQ Savant 1.5 pricing. The
  historic view uses it when OpenCode Go runs them without reporting a cost.

## 1.1.1

- Use far less memory and battery. Notchlet held on to the memory it needed to
  read your logs, up to hundreds of megabytes, long after it was done. Now it
  gives that back right away, also after a secret scan. Reading the logs takes
  about a quarter of the work and opening the notch about half.

## 1.1.0

- Watch your year from December 29. The notch asks to play Your 2026, which
  takes over the whole screen with your tokens, top model, projects, biggest
  day and what your plans were worth. It ends with an image to share. Click
  Later and it asks once more in January. The historic view can play it until
  the end of that month. It needs a Mac with Apple silicon.
- Find out what your agents call you. Your 2026 also counts how often you said
  please and thank you, how often you swore and how many agents worked for you
  at once. Then you get one of nine names, like Sailor or Night Owl. The
  counting happens on your Mac and keeps numbers, never what you wrote. The
  first launch reads your logs once more for it.
- See what ChatGPT's $100 and $500 Pro plans are worth. The share image only
  knew the price of the $20 and $200 plans.

## 1.0.1

- Stop calling Claude Code done while its subagents still work. The notch now
  waits until the main agent has their results and finishes its own turn.

## 1.0.0

- Choose which limits the main view shows. Open Main view in settings, click a
  limit to add or remove it and drag to put them in order. Up to eight fit, so
  Claude's weekly limit can sit next to its Fable limit and Codex's weekly.
- See which agents wait on you and go to them. They are listed above the
  gauges with their project and how long they have been waiting, and a click
  opens the terminal or editor each one runs in.
- Know when a limit stopped Claude Code. The line around the notch turns red,
  the list says when the limit is back and a notification says when the agent
  can go on. It also says so when a limit resets early.
- Hear when to use a saved limit reset. Notchlet tells you once you are almost
  out with a long wait ahead, and on the reset's last day. It never uses one.
- Hear when your plan ran out and you are now paying, and when a good part of
  a weekly limit will go unused. Each kind has its own switch under Alerts.
- See your cost by project. Models and Projects switch the table in the
  historic view. The first launch reads your logs once more to fill in the
  days they still cover.
- See when a provider is down. After a failed refresh Notchlet checks the
  provider's own status page and links to it, so you know it is not your Mac.
- Remove Cursor. Its gauges, history and settings are gone, and the first
  launch takes Notchlet's hook out of Cursor and its pasted token out of the
  keychain.
- Check if a leaked key is also in git. The secret scanner names the file in
  your latest commit that holds the same key.
- Open the notch with a keyboard shortcut. You record it in settings.
- Pick the display the notch shows on, or hide it in full screen.
- Stop missing a waiting agent on a busy Mac. Notchlet gave up on a hook that
  took more than 300 ms to send its message, and now waits two seconds.

## 0.9.2

- Add Opus 5.6 and Sonnet 5.6 pricing. Opus 5.6 includes Fast.
- Price Claude Code usage in fast mode at the Fast rate. Notchlet counted it
  at the standard rate, and days it already archived keep that.
- Price GPT-6.2 Cyber, plus GLM-5.3 Fast and Kimi K3.1 Pro Fast when OpenCode
  Go runs them.

## 0.9.1

- Show what's new after an update. The notch opens once with the first line
  of every change since the version you had, and Got it closes it.
- Bring back the historic view's earlier months. Since 0.9.0, a provider used
  for the first time, such as Antigravity, hid every day before its first one
  under All and in the image. Nothing was deleted.

## 0.9.0

- Add Antigravity. Its limits come from the `agy` CLI and its history from
  the editor's and the CLI's conversation transcripts.
- Rebuild the share view. The image comes as the notch or a poster in three
  colors, can lead with your API cost as a multiple of your plan and shows
  bars or a calendar. The options sit in one even column, choices that cannot
  apply are hidden, and the image can be shared or dragged out.
- Show several Codex accounts, each in its own `CODEX_HOME` folder, next to
  several Claude accounts. Accounts sit under their provider in the notch,
  so they no longer take a slot each, and settings shows how to add one.
- Bring back a Codex account whose login expired after ten idle days. The
  Codex CLI renews it when Notchlet asks it for the limits.
- Count your other Macs. Turn it on in settings and each Mac writes its
  daily totals to iCloud Drive, the historic view adds them up with each
  Mac's share under the models, and the image says how many Macs it covers.

## 0.8.5

- Add Gemini Helium pricing.

## 0.8.4

- Price DeepSeek V4.1 Flash, including Fast, and Muse Ember 1.1 when OpenCode
  Go runs them. Muse Ember 1.1 is free in Cursor.

## 0.8.3

- Add GPT-6.3 Astra pricing, including Fast.

## 0.8.2

- Price GLM-5.4, MiniMax M4 and Qwen4 Max when OpenCode Go runs them and
  leaves the cost blank.

## 0.8.1

- Price GPT-5.6 Sol at its list rate from December 1, when its promotion
  ended. Earlier days keep the promotional rate.

## 0.8.0

- Show several Claude accounts side by side. Notchlet finds every config
  folder signed in with `CLAUDE_CONFIG_DIR`, such as `~/.claude-work`, and
  gives each account its own gauges, history, notifications, secret scan and
  the line around the notch.
- Add GPT-6.2 Astra and GPT-6.2 Sol pricing, including Fast and Ultrafast,
  plus Gemini 4 Neon and Gemini 4 Hydrogen.
- Price usage at the full rate once a promotion ends: Gemini 4 Argon and
  Carbon from December 1, Gemini 3.6 to 3.8 Flash from January 1 and GPT-6.2
  Ultrafast from March 1. Earlier days keep the promotional rate.
- Token counts just under a million or a billion now read 1M or 1B instead
  of 1000K or 1000M.
- Keep the copy of a duplicated usage event that carries a cost, so spend is
  no longer dropped from the historic view.
- Treat odd-length hex in saved credentials as malformed.

## 0.7.1

- Add Claude Fable 5.2 and Claude Mythos 5.2 pricing, including fast mode,
  plus Gemini 4 Carbon.

## 0.7.0

- Add GPT-6 Cyber pricing, plus GPT-5.6 Cyber and GPT-5.5 Cyber.
- Price Codex cache writes at the cache-write rate instead of as input.

## 0.6.0

- Add GPT-6.1 Terra pricing, including Fast, plus DeepSeek V4.1 Flash 1017
  in Cursor.

## 0.5.0

- Install updates without asking. Notchlet downloads a new version in the
  background and relaunches into it once the Mac has sat idle for two minutes
  with the notch closed. It used to wait for a quit that never came.
- Move "Updated 5m ago" from under the gauges to beside the camera cutout,
  next to a new refresh button, so the notch no longer grows. With one
  provider the age sits under its name. The button spins while usage loads,
  fetches again when clicked and turns amber when a provider shows numbers it
  could not refresh.
- Add Claude Haiku 5.5 and Gemini 4 Argon pricing, plus Muse Wonder in Cursor.
  Price Sonnet 5.5 cache reads at their new discounted rate.
- Price Codex usage on Fast and Ultrafast at those rates instead of the
  standard rate.

## 0.4.6

- Add GPT-6.1 Sol, Claude Sonnet 5.5 and recent Gemini pricing, plus missing
  Grok, GLM, Kimi and Muse models in Cursor. Include verified cache and Fast
  rates, keeping Cursor prices separate where they differ from the vendor.
- Stop Claude from getting stuck rate limited. Notchlet now asks Claude for
  usage at most every 5 minutes, uses the numbers Claude Code already saved
  when they are recent and backs off properly when Claude says to wait.
- Keep the last usage numbers across restarts and updates, so the notch is
  never empty after a relaunch and does not fetch again right away.

## 0.4.5

- Scan new transcript records in small batches and remember progress across
  restarts. Defer scanning in Low Power Mode or when the Mac is hot.
- Read long transcript records faster and release archived history from memory.
- Share one background refresh schedule, pause work during sleep and retry
  persistent failures less often.

## 0.4.4

- Prevent a crash when the secret scanner scans thousands of Claude Code or
  Codex transcripts by passing files to the scanner in smaller batches.

## 0.4.3

- Prevent an unexpected exit if a helper stops while Notchlet is writing to it,
  including when a refresh is cancelled.

## 0.4.2

- Add GPT-6 Sol, GPT-6 Luna and Claude Opus 5.5 pricing, including cache reads
  and cache writes.

## 0.4.1

- Add GPT-6 Astra and Claude Mythos pricing. Correct Fable 5.1 cache reads,
  Sonnet 5 and GPT-5.6 Sol rates and GPT-5.6 cache writes.
- Codex permission checks no longer trigger a false amber line while the agent
  is working. Codex completion still shows blue; permission prompts cannot be
  distinguished from automatic approvals through its current hooks.
- Gauge time markers are off by default. Turn them on in settings, where an
  info icon explains what they mean. The marker is thicker, solid white and
  edged in black so it is easier to see on every gauge color.
- Claude Desktop token renewal reuses its storage key in memory. Failed
  Keychain reads pause until you retry in provider settings.
- Share graphs fit the selected period: numbers for Today, compact charts for
  7 days, daily charts for 30 days and a Calendar grid for 12 months. Choose
  Activity, Spend, Calendar or None, remembered per period. Graphs leave out
  dates before recorded history and keep quiet days visible.

## 0.4.0

- The notch draws a line around itself while an agent is waiting on you. Blue
  when it finished, amber when it is asking something. One switch in settings
  installs a two-line hook into Claude Code, Codex, Cursor and OpenCode, and
  takes exactly those lines back out again. The line clears when you hover the
  notch, when you switch back to the terminal that runs the agent, or on that
  session's next prompt.
- A notification when a limit passes a mark you set. Pick a percent per limit
  in settings and the notch opens on the refresh that already happens, once
  per cycle, remembered across relaunches.
- Claude Code limits without the CLI. If Claude Desktop is signed in, Notchlet
  reads the token it saved for its Code tab. It never refreshes that token, so
  Desktop stays signed in.
- A provider with no gauges says why: not signed in, login expired, rate
  limited, or a plan that reports no limits, and what to do about it.
- Leaked secrets in your chats. Notchlet ships betterleaks and scans the
  Claude Code and Codex transcripts on this Mac for API keys and tokens, once
  when the Mac is idle and then hourly over what changed, never sending
  anything anywhere. A find opens the notch with the kind of key, its first and last
  characters, and a link to how to fix it. Ignore it or report a
  false positive. One toggle in settings turns scanning off.
- A notification, whether a limit passed a mark or a key was found, now
  stays in the notch until you deal with it, and opens with the same
  animation as a hover.
- Notchlet starts at login, on a fresh install and once after this update.
  The switch in settings still turns it off.
- The share image says how much you got for your subscription. Claude Code,
  Codex and Cursor report the plan behind their limits, so the 30-day image
  shows the cost at API prices as a multiple of what that plan costs, with
  no typing. The image is a quarter of the size it was and copies in a third
  of the time.
- Settings explain the secret scanner and the agent line behind an info
  icon instead of a line of text, the Claude sign-in picker no longer
  stretches its page, and a chosen alert mark is blue.
- The historic view shows $0 for an empty period and drops the "History
  since" note.

## 0.3.0

- A history pane behind the bars icon in the corner, or a click on any
  gauge: cost and tokens for today, 7 days and 30 days, a 12-month activity
  graph with each day's models on hover, a 30-day cost line, and every
  model's input and output tokens. Read from Claude Code's transcripts,
  Codex's session rollouts, OpenCode's message database and Cursor's usage
  export, sealed day by day into Notchlet's own archive, since Claude Code
  deletes transcripts after 30 days. Cost is what the tokens would cost at API list
  prices, never a bill.
- Share your usage as an image. The share icon in the corner opens a card
  with the numbers from the history pane, the activity graph or the cost line,
  and every model's tokens, rendered as a PNG you can copy or save. Pick the
  period, the theme and what to include.
- Claude no longer goes stale while Claude Code is idle. An expired token is
  refreshed the way a second Claude Code process would do it, using Claude
  Code's own locks and write-back, so Claude Code stays signed in.
- A settings page per provider: pick how it signs in, see what it is using or
  why it cannot, and paste a Cursor session token or an OpenCode API key for
  machines where the app or CLI is not the source.

## 0.2.0

- Cursor and OpenCode usage, next to Claude Code and Codex. Cursor shows the
  monthly budget split across its two model pools. OpenCode shows the OpenCode
  Go windows, since Zen credits have no endpoint to read.
- Three providers at a time. Installed CLIs fill the slots in the order they
  register and the remaining toggles lock.
- Moving the mouse along the top of the screen no longer costs CPU while the
  notch is closed. The window is the size of the notch until you open it.
- A CLI you are not logged into says so instead of showing an error.

## 0.1.1

- No more keychain password prompts. Claude Code rotates its token every 8
  hours and rewrites its keychain item, which reset the permission each time.
  Notchlet now reads the item the same way Claude Code writes it.
- A Quit button in settings. There was no way to stop the app short of
  Activity Monitor.
- Picking a refresh interval no longer bounces you back to the usage view.

## 0.1.0

First release.

- Remaining Claude Code and Codex usage per rate-limit window, in the notch.
- A burn-rate verdict per window, so a number that looks fine but is being spent
  too fast says so.
- Hover the notch to expand. One active provider shows its full breakdown, two
  or three show a gauge each with hover drill-in.
- Works on displays without a notch, using a virtual one at the top centre.
- Auto-update through Sparkle, with a quiet icon in the notch instead of a popup.
- Anonymous analytics, off with one toggle in settings.
