![Sigil logo](bundle/AppIcon-preview.png)

# Sigil

Drive your whole Mac from the keyboard.

## What it is

Sigil is a small menu-bar app for macOS. Press a shortcut and everything you can click, in every
visible window on every display, gets a two-letter label. Type the two letters and Sigil clicks it
for you. A second shortcut shows all your open windows as previews, so you can jump to any of them
with a letter.

It works in native apps, browsers and Electron apps, with no plugins. It is free and open source.

![Hints over a YouTube page: each control and each video in the sidebar has its own label](docs/images/hints-youtube.jpg)

## Why this exists

I built Sigil because reaching for the mouse kept frustrating me. Every click means taking a hand
off the keyboard, finding the cursor, steering it across the screen (or across three screens),
landing on a small target, and coming back. I can see the thing I want right in front of me, but I
can't reach it without dragging the cursor all the way there.

Browsers solved this years ago. [Vimium](https://github.com/philc/vimium), the Vim-style extension
for Chrome, puts a short letter label on every link; you type the label and the link is clicked.
But Vimium stops at the edge of the web page. It can't reach the browser's own toolbar, let alone
Finder, Slack, or a window on another display.

I wanted that for all of macOS, so I made it.

## How I use it

I use two things, in this order: keyboard hints, then the window switcher.

### 1. Keyboard hints

Press **Control + Option + Space**. Every button, link, tab, text field and menu-bar item gets a
label. Type its two letters to activate it.

![Close-up: the labels sit on the corner of each control](docs/images/hints-closeup.png)

- Every visible window on every display is covered in one pass, not only the frontmost app
- Labels are always two characters, so every target costs the same two keystrokes

| Key | Action |
|-----|--------|
| **Control + Option + Space** | Show or hide hints |
| two letters | Activate the labelled element |
| **Delete** | Undo the last typed character |
| **Esc** | Cancel |
| a mouse click, switching app or Space, or 5 seconds without a key | Hide hints |

### 2. Window switcher

Press **Control + Option + Tab**. A panel opens on your main display and shows every on-screen
window, across all displays, as a large preview with a letter. Type the letter to jump to that
window.

The window you want should come first:

- Windows you can see come first, then windows hidden behind others (slightly dimmed)
- Within each group, windows are ranked by how recently you used them, whether their app is
  playing audio, and whether their title just changed
- A green **♪** marks a window whose app is playing audio; a green **●** marks one whose title just
  changed

| Key | Action |
|-----|--------|
| **Control + Option + Tab** | Open the switcher; press again to close |
| the letter on a preview | Focus that window |
| **Return** | Focus the first preview |
| **Delete** | Undo the last typed letter |
| **Esc**, a click outside the panel, or 10 seconds without a key | Cancel |

> Only windows on screen are listed. Minimized windows and windows on other Spaces are left out.
> Audio is attributed to the app, not the window: when one Chrome window plays music, every
> Chrome window shows ♪ and the one you used last comes first.

## Permissions, and why Sigil asks

| Permission | When it asks | Why |
|------------|--------------|-----|
| **Accessibility** (required) | First launch | To find what is clickable on screen, to click it for you, and to notice its shortcuts and the letters you type |
| **Screen Recording** (window switcher only) | First time you open the switcher | To show window previews and titles |
| **Automation for Google Chrome** (Chrome workspaces only) | First time Sigil reads or restores Chrome's tabs | To save and reopen the tabs of a workspace |

You can change these in System Settings → Privacy & Security. The menu-bar icon shows a ⚠︎ until
Accessibility is granted, then Sigil starts on its own.

### "Sigil is requesting to bypass the system private window picker"

macOS 15 and later can show this message:

> "Sigil" is requesting to bypass the system private window picker and directly access your screen
> and audio.

It comes from the window switcher. macOS would rather have apps use its own picker, where you choose
one window to share each time. The switcher has to show all your windows at once, so it captures
them directly, and macOS asks whether that is okay.

- **Your screen:** Sigil takes still pictures of your windows for the previews. They stay in memory
  and are never saved. It takes them when the switcher opens, or a moment earlier when you hold the
  shortcut's modifier keys (Control and Option by default), so the macOS recording indicator can
  appear then too
- **Your audio:** Sigil does not record it. The message mentions audio because macOS uses one
  permission for both. Sigil only asks macOS which apps are playing sound, to show the ♪

Choose **Allow** if you want the previews. Without it, keyboard hints still work. macOS repeats the
question from time to time, and Sigil cannot turn that off.

## Install

Download the latest `.dmg` from [Releases](https://github.com/raymustang7/sigil/releases/latest),
open it and drag Sigil to Applications. Releases are signed and notarized. Sigil needs macOS 14 or
later.

The version you are running is shown at the top of the Sigil menu.

## Also in Sigil

I don't use these day to day, but they are there if you want them.

### Workspace manager

A workspace is a saved window layout for **one display**: which apps have windows there, where
each window sits, and how they stack. Save one for each kind of work, such as coding, writing or
a call, and switch between them instead of dragging windows around. Each display keeps its own
list, so changing the workspace on one screen leaves the others alone.

Press **Control + Option + W** to open the workspace picker on your main display: every saved
workspace is listed under its display with a letter, and typing the letter switches that
display to it. Esc, the shortcut again, a click outside the panel, or 2 seconds without a key
closes the picker.

To save, update or delete workspaces, open the Sigil menu → **Workspaces**:

![The Workspaces submenu: saved workspaces listed under each display, with the active one ticked](docs/images/workspace_menu.png)

- **Save Current as New Workspace…** snapshots what is on that display now
- Click a workspace to switch to it. Apps that aren't running are launched, windows are moved
back into place and re-stacked, and windows on that display that aren't part of the workspace
are minimized, never closed
- **Update “…” Snapshot** overwrites the active workspace with the current layout
- **Delete…** removes a workspace

Switch in Progress

![Switching workspaces: the display is dimmed behind a “Switching to Work” message](docs/images/workspace_switch.png)

Two apps are restored more deeply than position alone:

- **Google Chrome**: the tabs of each window and which one is active. Missing tabs are
reopened; existing tabs are never closed
- **Claude desktop**: the chat each window was showing

### Settings

Open the Sigil menu → **Settings…**

![The Settings window: appearance, hint budget and the workspace option](docs/images/settings.png)

**Custom hint limit.** The *hint budget* is the most hints Sigil shows at once: 800 by default,
adjustable from 100 to 1225. The budget is shared fairly across visible windows, so a busy
front window never starves the ones behind it. Lower it for a calmer screen and a slightly
faster scan; raise it if you keep many dense windows open. 1225 is the ceiling because that is
how many two-character labels exist, which keeps every hint at two keystrokes.

**Update workspace when leaving it.** Off by default, so a workspace changes only when you
save or update it yourself. Turn it on and Sigil re-snapshots the workspace you are leaving on
every switch, so tabs you opened and windows you moved are there when you come back.

**Appearance.** Hints and Sigil's own windows can follow the system's Light/Dark setting or be
pinned to either one.

**Shortcuts.** Hints, the window switcher and the workspace picker each have a shortcut you
can change: click **Record** and press the new combination (Esc cancels), or **Reset** to go
back to the default. The shortcuts named in this README are the defaults. A change applies at
once. Two rules: a shortcut must include Control, Option or Command, and two functions cannot
share one. Sigil keeps a shortcut's key presses for itself, so the app in front never receives
them; Sigil does not stop you from choosing a combination that an app or macOS also uses, so
pick one you do not need elsewhere.

## How it works

Sigil is a small menu-bar app written in Swift, with no dependencies beyond the macOS SDK. It
has no window of its own most of the time; it listens for its hotkeys and draws over other apps
only while you are using it.

**Hints** are a four-step pipeline, run each time you press the hotkey:

1. **Scan.** Sigil walks the Accessibility tree of every visible window and collects the

   elements that can be pressed or focused, skipping anything hidden behind another window.
2. **Label.** The elements are trimmed to the hint budget, shared across windows, and each gets

   a unique two-character label.
3. **Draw.** A transparent, click-through window on each display paints the labels over their

   targets. Nothing underneath is disturbed.
4. **Act.** When you finish typing a label, Sigil presses the element through the Accessibility

   API. For web content that ignores that, it falls back to a synthetic mouse click at the
     element's position.

A single global keyboard tap sits in front of all this. It passes every keystroke through
untouched until a hotkey fires, then routes keys to the active mode until that mode ends.

**Workspaces** are snapshots. Saving one records, for a single display, each window's app,
position and stacking order, plus Chrome's tabs (read over AppleScript) and Claude's current chat
(read from its Accessibility tree). Switching replays the snapshot: launch what's missing, move
and re-stack windows, minimize the rest. Snapshots are plain JSON in
`~/Library/Application Support/Sigil/workspaces.json`.

| Concern | Component |
|---------|-----------|
| Global hotkeys and keystroke routing | `InputTap` (`CGEventTap`) / `InputCoordinator` |
| Finding actionable elements in every visible window | `AccessibilityScanner` |
| Sharing the hint budget across windows | `HintBudget` |
| Short, unique labels | `HintGenerator` |
| Accessibility ↔ screen coordinates across displays | `Geometry` |
| Click-through overlay | `OverlayController` / `OverlayView` |
| Activating the target (press → focus → synthetic click) | `ActionExecutor` |
| Hint mode end to end | `HintModeController` |
| Window switcher: hotkey mode and focusing | `WindowSwitcherController` / `WindowSwitcher` |
| Window ranking (weights at the top) | `WindowScore` |
| On-screen windows and how much of each is showing | `WindowCatalog` / `Occlusion` |
| Background activity tracking | `WindowActivityTracker` / `AudioActivity` / `WindowCapture` |
| Switcher grid and glass panel | `SwitcherGridLayout` / `SwitcherPanel` |
| Workspaces | `WorkspaceMenuController` / `WorkspacePickerController` / `WorkspaceSwitcher` / `WorkspaceStore` |
| Settings and customisable shortcuts | `SigilSettings` / `Shortcut` / `SettingsWindowController` |

## Build and run

You need Xcode with the Swift 6 toolchain.

```bash
# Build and assemble a code-signed .app bundle
./scripts/bundle.sh

# Launch it
open .build/Sigil.app
```

A real `.app` bundle is required: macOS ties the Accessibility grant to the app's bundle
identity and code signature, so running the bare SwiftPM binary gives flaky permission
behaviour.

`bundle.sh` signs with a *Developer ID Application* certificate if your keychain has one. If
not, it falls back to a self-signed identity (create it once with
`./scripts/create-signing-cert.sh`) so the permission grant survives rebuilds, and finally to
ad-hoc signing, which loses the grant on every build. Set `SIGN_IDENTITY` to choose an identity
yourself.

For a quick compile check or to run the tests during development:

```bash
swift build
```

```bash
swift test
```

To package a distributable `.dmg`, see `scripts/dmg.sh`.

## License

[MIT](LICENSE)
