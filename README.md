# SiftBar

[![CI](https://github.com/andrediasgustavo/SiftBar/actions/workflows/ci.yml/badge.svg)](https://github.com/andrediasgustavo/SiftBar/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/andrediasgustavo/SiftBar)](https://github.com/andrediasgustavo/SiftBar/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**Your Mac, explained before it changes.**

SiftBar is a macOS menu bar app that shows you how your Mac is doing, what is
using RAM and CPU, what starts at login, and what is taking up disk space — then
lets you choose what to clean up or uninstall. Every finding comes with a
plain-language explanation, on-demand technical details, and the exact command
SiftBar will run. Nothing happens without your confirmation.

[**Download for macOS**](https://github.com/andrediasgustavo/SiftBar/releases/latest/download/SiftBar.dmg)

![SiftBar overview](docs/screenshots/overview.png)

## What it does

- **Live Menu Bar Popover** — one click on the menu bar icon shows live Storage
  and Memory bars, how much safe cache can be cleaned, your top 3 running apps
  (with confirmation-guarded **Quit**), real attention callouts, and direct
  links into each dashboard section.
- **Overview** — three clickable health cards (**Storage**, **Memory & Apps**,
  **Startup & Services**), an optional **Changes since last scan** delta banner,
  and a focused **Worth your attention** list that separates real alerts from
  cleanup opportunities — no false alarms for normal running apps or personal
  folders.
- **Storage** — container-level usage matching System Settings, a compact space
  map with four plain groups (surfacing **Trash**, **Homebrew**, and **Cloud
  storage** out of **macOS and protected** without double counting), a Trash
  callout with **Open Trash in Finder**, and three clear tabs:
  - **Safe to clean** — recreatable app caches, developer caches (Xcode
    DerivedData, iPhone device support, npm, pnpm, Bun, Gradle, Homebrew, uv,
    Cargo, Go, Expo), and iOS/iPadOS simulators safely removable via Apple's
    `simctl`.
  - **Leftovers** — Application Support data from apps no longer installed,
    checked against `/Applications`, Homebrew Caskroom, Setapp, Spotlight, bundle
    IDs, and installer receipts, labelled **High**, **Medium**, or **Low**
    confidence. Low-confidence rows stay read-only.
  - **Large files & app data** — read-only inspection with always-visible
    **Reveal in Finder** for large files/folders in Downloads, Desktop, and
    Documents, old Downloads installers (`.dmg`/`.pkg`/`.iso`), stale project
    build folders (`node_modules`, `target`, `.build`, `.venv`), and large app
    data (Docker, OrbStack, UTM, Parallels, VMware, iPhone backups, Xcode
    archives, Steam, and Cloud Storage).
- **Memory & Apps** — Activity Monitor-style RAM breakdown (app, wired,
  compressed, cached, free), swap and pressure, plus every running app you can
  quit (including small/stuck apps), with **% CPU**, unresponsive (`T`/`Z`)
  detection, real app icons, and sorting by **Memory**, **CPU**, or **Name**.
  Memory numbers are never mixed with disk numbers.
- **Startup & Services** — login agents, system-wide daemons (locked because
  they require administrator rights), and Homebrew services in one tabbed view.
  SiftBar reads `.plist` metadata to show friendly app names and flags
  **orphaned login items** pointing to missing binaries.
- **Apps (Transparent Uninstaller)** — pick any installed third-party app to
  inspect every file it leaves across macOS (`Application Support`, `Caches`,
  `Preferences`, `Saved Application State`, `Logs`, `WebKit`, `HTTPStorages`,
  `Containers`, and `LaunchAgents`), see the total footprint, and move only the
  selected items to the Trash after reviewing every path.
- **Ignore items & scan deltas** — ignore expected items from any row's
  **Details** drawer or context menu (and restore them anytime from **Ignored
  Items**), and track significant disk or startup changes between scans.

## How it works

1. **Analyze** — a read-only scan of memory, processes, startup items, services,
   disk, caches, leftovers, and stale dev artifacts. The scan shows its four
   steps with live progress and can be stopped at any time.
2. **Review** — Overview surfaces only real alerts and high-value cleanup
   opportunities; each section has search, filters, and an inline **Details**
   (`ⓘ`) toggle to inspect paths and commands without cluttering the list.
3. **Apply** — select the items you want, review the exact commands and paths in
   the confirmation sheet, and confirm. Succeeded items disappear immediately
   while SiftBar refreshes the numbers.
4. **See the result** — a result card separates space freed immediately
   (`simctl`), disk bytes moved to the Trash, and RAM released by quitting apps.
   **Export** (`⌘E`) saves the full report as Markdown (including CPU, deltas,
   evidence, commands, and confidence labels) with your home path abbreviated to
   `~`.

## See it in action

### Glanceable health from the menu bar

<p align="center">
  <img src="docs/screenshots/menu-popover.png" alt="SiftBar menu bar popover" width="356" />
</p>

Click the filter icon in the menu bar to see live Storage and Memory usage,
reclaimable safe caches, top apps, and real alerts without opening the full
window.

### Executive Overview

![SiftBar overview](docs/screenshots/overview.png)

Three clickable health cards, a dismissible scan-delta banner when something
notable changed, and a calm **Worth your attention** queue that distinguishes
real warnings from safe cleanup opportunities.

### Storage: where space goes and what you can clean

![Storage page](docs/screenshots/disk.png)

The Storage section opens with Used, Free, Safe to clean, and Trash, a compact
space map, a direct **Open Trash in Finder** callout, and three focused tabs
(**Safe to clean**, **Leftovers**, and read-only **Large files & app data**).

![Storage details](docs/screenshots/disk-details.png)

**Show details** reveals plain sub-buckets including **Homebrew**, **Cloud
storage**, and **Trash** with inline Finder shortcuts; raw `du` commands, APFS
volumes, and purgeable space stay behind **How SiftBar measured this**.

### Memory & Apps

![Memory and apps](docs/screenshots/memory.png)

Activity Monitor-aligned RAM breakdown paired with every running app you can
quit, real app icons, `% CPU` badges, explicit `RAM` units, sorting by Memory /
CPU / Name, and on-demand **Details** instead of repeated `ps` commands.

### Startup & Services

![Startup and services](docs/screenshots/startup.png)

Login agents, locked system daemons (with **Reveal in Finder**), orphaned agents
pointing to missing executables, and Homebrew services — filterable by tab.

### Transparent App Uninstaller

![App Uninstaller](docs/screenshots/apps.png)

Select any installed third-party app to inspect its full footprint across
`~/Library` and `/Applications`, warn if the app is still running, lock
admin-owned bundles, and move selected components to the Trash only after
confirming every path.

### Confirmation, not automation

![Confirmation sheet](docs/screenshots/confirmation.png)

The confirmation sheet lists the exact commands and paths for every selected
item. No bulk "clean everything" button, no hidden actions.

### A receipt for your cleanup

![Cleanup result](docs/screenshots/result.png)

*Example result from synthetic demo data.* SiftBar reports disk bytes moved to
the Trash separately from space freed immediately and RAM released by quitting
apps, and reminds you to empty the Trash to actually free disk space.

### One optional permission, not a wall of prompts

![Full Disk Access onboarding](docs/screenshots/access.png)

macOS protects Desktop, Documents, and Downloads separately. The first time you
open the dashboard, SiftBar explains what is missing and offers one optional
Full Disk Access grant. Choose **Not Now** and the app keeps working with a
partial disk map; an **Add access** link in Storage lets you complete access
later with no repeated folder prompts.

## Safe by design

- **Read-only by default.** Analyze and App Uninstaller inspection never change
  anything.
- **No "clean everything" button.** Every action is explicitly selected and
  confirmed.
- **Full transparency.** Every command and path is shown before it runs.
- **Never touches SIP-protected paths** such as `/System` and `AssetsV2`.
- **Protected processes are never actionable.** They are labelled `Protected`,
  excluded from attention counts, and offer Activity Monitor instead of a quit
  action.
- **Strict whitelists with TOCTOU symlink checks.** Caches, leftovers, and App
  Uninstaller components are each checked against strict path rules both before
  and immediately prior to moving to the Trash (`lstat` rejects symlinks,
  traversal, `com.apple.*`, hidden entries, and SiftBar itself).
- **Low-confidence leftovers and large personal/dev files are read-only.**
  SiftBar reveals them in Finder instead of offering deletion.
- **System-wide launch items and non-writable app bundles stay locked** because
  they require administrator rights.
- **No account, no telemetry, no network calls.** SiftBar works 100% locally.

## Install

1. Download the latest **[SiftBar.dmg](https://github.com/andrediasgustavo/SiftBar/releases/latest/download/SiftBar.dmg)**.
2. Open the DMG and drag **SiftBar** into **Applications**.
3. Eject the DMG. SiftBar runs in the menu bar — look for the filter icon.
   There is no Dock icon.

**Requirements:** macOS 13 or later. Universal build for Apple Silicon and
Intel Macs.

### First launch: the macOS security prompt

SiftBar is **ad-hoc signed and not notarized yet**, so macOS blocks it the
first time. This is expected, and you only need to approve it once.

**macOS 15 (Sequoia) and later**

1. Open **Applications** and double-click **SiftBar**. macOS shows a warning;
   click **Done** (not **Move to Trash**).
2. Open **System Settings → Privacy & Security** and scroll down to
   **Security**.
3. Find the message about SiftBar and click **Open Anyway**.
4. Authenticate with Touch ID or your password, then click **Open** in the
   final dialog.

**macOS 13 and 14**

1. Open **Applications**, right-click **SiftBar**, and choose **Open**.
2. Click **Open** in the confirmation dialog.

After this first approval, a normal double-click opens SiftBar. Do **not**
disable Gatekeeper globally or run `spctl --master-disable`.

<details>
<summary>Advanced: removing the quarantine attribute</summary>

If the dialogs above are unavailable (for example, on a machine managed by
MDM), you can remove the quarantine flag from the app you just installed:

```bash
xattr -dr com.apple.quarantine /Applications/SiftBar.app
```

Only do this if you downloaded the DMG from this repository and trust it.
This bypasses Gatekeeper's first-launch check; it is not required for normal
installations.
</details>

### One permission instead of three

macOS protects **Desktop**, **Documents**, and **Downloads** separately, so a
naive scan triggers three different permission prompts. macOS has no API to
combine them; **Full Disk Access** is the single consent that covers all three.

Without Full Disk Access, SiftBar skips those three folders. The first time
you open the dashboard it shows a one-time, optional sheet explaining what is
missing; the app keeps working normally if you choose **Not Now**. The Storage
map then shows **Your files — Not measured** with an **Add access** link, so
you can complete access later without a permanent banner.

1. In the sheet, click **Open Full Disk Settings…**.
2. In **System Settings → Privacy & Security → Full Disk Access**, click **+**,
   choose **SiftBar** in Applications, and turn its switch on.
3. Return to SiftBar and click **Restart & Check Access**. SiftBar closes,
   reopens, and checks the permission automatically. If access is available,
   the sheet closes and a fresh analysis starts.

Prefer not to grant Full Disk Access? Choose **Choose Folders Instead…**.
macOS will then ask once per protected folder, and SiftBar remembers your
choice.

SiftBar never asks for administrator rights or runs `sudo`.

## Usage

1. Click the filter icon in the menu bar to inspect live Storage, Memory, top
   apps, and alerts, or open the full dashboard (`⌘D`).
2. Press **Analyze** (`⌘R`). The scan shows its progress and can be stopped; it
   is read-only. On first launch the dashboard opens on a short welcome screen
   with a single **Run First Analysis** button.
3. Use **Overview** for a quick health check and direct links into **Storage**,
   **Memory & Apps**, and **Startup & Services**.
4. Open **Storage** to inspect the space map, switch between **Safe to clean**,
   **Leftovers**, and **Large files & app data**, or open Trash in Finder.
5. Open **Memory & Apps** to sort running apps by Memory, CPU, or Name, expand
   grouped helpers, and quit individual PIDs.
6. Open **Startup & Services** to filter login agents, locked system daemons,
   orphaned launch items, and Homebrew services.
7. Open **Apps** anytime (even before Analyze) to inspect any installed
   third-party app's full footprint and move selected files to the Trash.
8. Click **Details** (`ⓘ`) on any row to inspect raw commands/paths or **Ignore**
   expected items (restore anytime from **Ignored** in the sidebar footer).
9. Select changeable items with checkboxes, review the exact commands in the
   confirmation sheet, and confirm.
10. Open **History** (`⌘Y`) for an audit log of past actions, **Export** (`⌘E`)
    for a Markdown report, `⌘F` to focus search, and `⌘Q` to quit.

## Build from source

**Requirements:** macOS 13 or later, Swift 5.9+, and Command Line Tools.
Full Xcode is only needed for `swift test` and XCUITest.

```bash
git clone https://github.com/andrediasgustavo/SiftBar.git
cd SiftBar
./scripts/run.sh
```

`run.sh` builds a release binary, assembles `dist/SiftBar.app`, signs it ad-hoc,
and launches it.

| Command | Result |
|---|---|
| `./scripts/run.sh` | Build (release), bundle, sign, and launch |
| `./scripts/build.sh` | Build `dist/SiftBar.app` without launching |
| `./scripts/test.sh` | Run the unit test suite without Xcode (local fallback) |
| `./scripts/check.sh` | Local gate: unit tests + XCUITest (when Xcode is available) |
| `./scripts/install-hooks.sh` | Install `test.sh` as the pre-commit hook |
| `./scripts/package.sh` | Build `dist/SiftBar.dmg` |
| `./scripts/clean.sh` | Remove `.build/` and `dist/` |

The interaction suite (`Tests/XCUITests/`, generated project via
`project.yml`) runs with full Xcode and XcodeGen: `./scripts/check.sh` runs it
automatically when both are installed, and CI runs it in the `UI tests
(XCUITest)` job — covering first run/Stop, Overview health cards, compact
Storage map and tabs, row Details disclosure, sidebar search, risk and
confidence filters, Ignore/Restore, App Uninstaller preview, simulator deletion
confirmation, History, the result card, and Full Disk Access restart.
Run `SIFTBAR_SKIP_HOOK=1 git commit` to bypass the pre-commit gate once.

## License

Released under the [MIT License](LICENSE). © 2026 André Dias.

---

Source code, issues, and release notes:
[github.com/andrediasgustavo/SiftBar](https://github.com/andrediasgustavo/SiftBar)
