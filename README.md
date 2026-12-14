<p align="center">
  <img src="QuotaBar/Assets.xcassets/AppIcon.appiconset/icon_512x512.png" alt="QuotaBar" width="128">
</p>

<h1 align="center">QuotaBar</h1>

<p align="center">
  <b>How much Codex and Claude you have left — in your macOS menu bar.</b>
</p>

<p align="center">
  <a href="https://github.com/cayde-6/QuotaBar/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/cayde-6/QuotaBar?style=flat-square"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?style=flat-square">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/github/license/cayde-6/QuotaBar?style=flat-square"></a>
</p>

<p align="center">
  <img src="docs/menu-bar.gif" alt="The two menu bar indicators, and the popover that opens on click">
</p>

QuotaBar puts two compact indicators in the menu bar — one for Codex (OpenAI),
one for Claude (Anthropic) — showing the quota you have **left** in the
available limit windows. Click for a small popover. No windows, no Dock icon.

If you'd rather not spend menu bar width on it, the same readout can live in a
small floating widget you park against a screen edge — see
[Where the readout lives](#where-the-readout-lives).

It reads the credentials the two CLIs already store on your Mac. It never logs
in, never touches a refresh token, never writes a credential anywhere. If
Claude's access token has expired, pressing `Refresh` only asks the Claude Code
CLI to refresh its own (details at the bottom of this page).

## Install

**[Download the latest `.dmg`](https://github.com/cayde-6/QuotaBar/releases/latest)**, mount it,
and drag `QuotaBar.app` onto the `Applications` alias next to it.

Once installed, QuotaBar updates itself: it checks for a new release in the
background and offers to install it (Settings → `Check for Updates…` does it
on demand). Updates are verified with an EdDSA signature before they're
installed.

Requires **macOS 14 (Sonoma) or later**, plus whichever CLIs you want to
track — [`codex`](https://github.com/openai/codex) and/or
[Claude Code](https://claude.com/claude-code), signed in. A provider you don't
have simply doesn't appear. You can also hide either provider in Settings.

> **First launch:** Release builds are ad-hoc signed and not notarized by
> Apple. If macOS says it cannot verify the developer, use the steps below only
> if you downloaded the app from the official QuotaBar release linked above
> and trust the download.
>
> 1. Try opening `QuotaBar.app` from **Applications**, then dismiss the alert.
> 2. Open **System Settings → Privacy & Security**, scroll to **Security**,
>    and click **Open Anyway** next to the QuotaBar warning.
> 3. Confirm when macOS asks. See [Apple's first-launch guidance](https://support.apple.com/en-us/102445).
>
> Do not override a warning that the app is damaged or will harm your Mac.

## Reading the indicators

When both windows are available, each provider shows two numbers, stacked:
the short (5-hour) window on top and the weekly window below. If only one
window is reported, only its number appears. All numbers are **remaining**
percentages, not used ones.

| Colour | Remaining |
|--------|-----------|
| green  | 50% or more |
| yellow | 20–49% |
| red    | under 20% |

The provider icon stays neutral — it follows the menu bar's own light/dark
appearance — so only the numbers carry meaning. Three other states:

- **`—` instead of a number** — no limit data is available yet.
- **A single `PLAN` column instead of the two windows** — some Codex plans
  (`business`, for one) meter spend against a plan allowance instead of rolling
  5-hour and weekly windows, and report no windows at all. QuotaBar shows that
  allowance and its reset date in their place.
- **`!` next to the icon** — the last refresh failed, or the data on screen is
  at least one selected refresh interval old. The last known-good numbers stay
  visible, across restarts too; open the popover to see what went wrong. The
  reason is kept to a line or two so it can't push the numbers off the card —
  hover it to read one that got cut off. *"Usage format changed"* means Codex or
  Anthropic changed the data QuotaBar reads; neither source is a published API,
  so check for a QuotaBar update.
- **No icon at all** — that provider isn't set up on this machine, so it drops
  out of the menu bar and the popover entirely instead of sitting there
  permanently marked `!` over nothing.

Providers are independent: if one is unreachable, blocked, or slow, the other
still updates and displays normally.

`Refresh every` in Settings offers 1, 5, 15, 30 or 60 minutes (default 5).
The choice persists across launches. Changing it restarts the timer immediately
and does not itself trigger a refresh.
Data becomes stale after the selected refresh interval (for example, 60 minutes
when refreshing hourly). Changing the interval immediately re-evaluates existing
data. Age checks run at the next snapshot expiry and after waking from sleep;
there is no separate minute-by-minute timer.

## Where the readout lives

`Show as` in Settings picks the surface: **Menu bar** (the default), **Widget**,
or **Both**.

The **Providers** switches let you show Codex, Claude, or both. A hidden
provider disappears from every readout and QuotaBar stops checking its usage.
Turning it back on starts a refresh immediately. If both are hidden, the menu
bar item stays available so you can reopen Settings.

The widget is a small dark strip that floats above your windows, with one cell
per provider: a ring around the provider's mark for the shortest available
window, and that window's percentage under it in white. If Codex reports only
a weekly limit, the ring and percentage show that limit. The ring is the
provider's own colour and stays that colour whatever the number is — unlike
the menu bar and the limits card, it is not a green / orange / red warning. `—` means that window
has no data; `!` means the last refresh failed or the numbers are at least one
selected refresh interval old.

Click the widget and a dark card opens beside it with the available windows,
their reset times, when the data was last updated, a
`Refresh` button and a gear that opens Settings. It closes on Escape or on a
click anywhere outside it.

<p align="center">
  <img src="docs/widget.gif" alt="The widget docked to the right edge, and the card it opens">
</p>

Drag the widget anywhere; when you let go it docks to whichever screen edge it
ended up nearest — left, right or bottom — and stays there across launches. It
turns to match: a column on the side edges, a row along the bottom, square on
the docked side so it reads as part of the edge rather than as something parked
next to it. There is deliberately no top edge; that one belongs to the menu bar.

<p align="center">
  <img src="docs/widget-drag.gif" alt="The widget coming loose from the edge while dragged, and snapping back when released">
</p>

The position is remembered as a fraction along its edge rather than as pixels,
so changing resolution or unplugging the display it lived on can't strand it
off-screen; a display that disappears sends it back to the one with the menu
bar.

The widget stays visible on every Space and over full-screen apps — being
visible while something else is filling the screen is most of the point. If
neither provider is visible there is nothing to draw and the widget doesn't
appear at all; in that case the menu bar item stays visible whatever `Show as`
says, so Settings — and `Quit` — never becomes unreachable.

## Settings

There is no Dock icon and no menu bar menu, so Settings opens from the gear in
whichever readout you have: the menu bar item's popover, or the widget's card.
It holds the provider switches, surface choice, refresh interval,
`Launch at Login`, update checks, and `Quit`. Escape or ⌘W closes it.

<details>
<summary><b>When exactly a provider is hidden</b></summary>

A provider is hidden only when it has never returned valid data **and** the
reason is unambiguous:

- the `codex` CLI isn't installed (the login shell exits 127), or
- Claude Code has no credentials in the Keychain.

Anything that might be temporary keeps the provider visible with its `!` — a
locked Keychain, an expired token, a network failure, a timeout, or `codex`
installed but signed out. Install the missing CLI or sign in and the icon
returns on the next refresh; nothing needs restarting.

If Anthropic rate-limits the Claude usage check, QuotaBar shows a warning and
pauses automatic Claude requests for at least 15 minutes (or longer if the
server asks). A manual Refresh can retry sooner. QuotaBar keeps the last
Claude numbers it fetched, including across restarts, marked `!` once they
are older than the refresh interval.

If no provider is visible, the menu bar shows a single gauge glyph rather than
collapsing to an empty item, so Settings — and `Quit` — stays reachable.

</details>

<details>
<summary><b>Keychain access, and why macOS asks again</b></summary>

QuotaBar reads Claude Code's own OAuth credentials from the macOS Keychain
(item `Claude Code-credentials`), which needs your permission the first time:
*"QuotaBar wants to access key 'Claude Code-credentials'"*. Choose
**Always Allow**.

That grant does not last forever, and not because of a bug here. Claude Code
rewrites the Keychain item every time it refreshes its own OAuth token, and a
rewritten item comes back with a fresh list of trusted applications — so
QuotaBar's permission is dropped every few hours.

**Background refreshes are therefore never allowed to show that prompt.** Only
two paths may: the first refresh after launch, and pressing `Refresh` yourself
(or switching the provider back on).
Everything else (the timer, waking from sleep) fails quietly instead, showing
`!` in the menu bar and *"Keychain access needed — click Refresh"* in the
popover. One click restores it. Without this rule the app would stack up system
dialogs overnight.

The prompt appears only when the item has actually changed since the last
successful read; unchanged items are answered from memory. Background refreshes
never show it.

</details>

<details>
<summary><b>Why App Sandbox is disabled</b></summary>

App Sandbox is intentionally off, and there is no entitlements file. QuotaBar
needs to:

- Read a Keychain item created by a different application (Claude Code), which
  sandboxed apps cannot do without a shared keychain-access-group entitlement
  that Claude Code doesn't provide.
- Launch an external process (`codex app-server`) via a login shell, which the
  sandbox blocks.

In exchange, QuotaBar is deliberately read-only: it never writes credentials
anywhere, never logs tokens or credential contents, never touches the refresh
token and never performs a login flow of its own.

If Claude's access token has expired (or the Keychain item is old enough that it
probably has), QuotaBar asks the Claude Code CLI to refresh it by running
`claude mcp list` through a login shell. This happens only when you press
`Refresh` or when you switch the provider back on in Settings, at most once a
minute. Neither the refresh at app launch nor background refreshes run the CLI;
with an expired token they show *"Token expired — click Refresh"*. If the CLI ran
and the token is still expired, the message becomes *"Token expired — run claude
to sign in again"*. The command sends no model request and uses
none of your limit, but it checks the connection to your configured MCP
servers: remote (HTTP/SSE) ones receive a network request. Local stdio servers
are not started, because the command runs in a temporary folder that Claude Code
does not trust. The CLI then refreshes and stores its own token; QuotaBar
re-reads it afterwards.

</details>

<details>
<summary><b>Releasing</b></summary>

Releases run from **Actions → Release → Run workflow**. The workflow builds, tests,
packages the DMG, signs it for Sparkle and publishes `appcast.xml`, the versioned
DMG and a copy named `QuotaBar.dmg` at a stable download URL on GitHub Releases.

The public half of the signing key is already in `SUPublicEDKey`; the private half
lives in the `SPARKLE_PRIVATE_KEY` repository secret. To keep a local copy, import the
key file into your Keychain with `./bin/generate_keys -f sparkle_private_key`.

To replace the key pair (only if the private key is lost: installed copies will then
need one manual reinstall), make a new one on a Mac with Sparkle's tools
(from the [Sparkle release](https://github.com/sparkle-project/Sparkle/releases) archive):

```sh
./bin/generate_keys              # stores the private key in your login Keychain, prints the public key
./bin/generate_keys -x sparkle_private_key
gh secret set SPARKLE_PRIVATE_KEY --repo cayde-6/QuotaBar < sparkle_private_key
rm sparkle_private_key
```

Put the printed public key in `SUPublicEDKey` in `QuotaBar/Info.plist`. Keep the
Keychain copy: losing the private key means installed copies can't verify any
future update. The workflow refuses to release while either half is missing.

</details>

## Licence

[MIT](LICENSE) © 2026 Maxim Egorov.

Not affiliated with, endorsed by, or supported by OpenAI or Anthropic.
