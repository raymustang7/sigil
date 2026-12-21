# Window switcher with previews, ranked by visibility and activity — design

**Date:** 2026-12-10 · **Status:** approved

## Intent

Cmd-Tab shows one small icon per app. The user wants one shortcut that shows every open
*window*, across all displays, as a large preview, in an order that puts the windows that
matter now first: what is visible, then what is hidden behind other windows, each sorted by how
recently it was used and whether it is doing something (playing audio, streaming a reply).

The existing text switcher (`Control + Shift + Space`, type to filter, `1–9` to pick) is not
used by its owner: hints already cover everything visible, and the text list has no order and
no previews. It is removed and its shortcut is reused.

Hints stay the tool for acting on what is visible. The switcher is the tool for reaching a
window, above all one that hints cannot reach because it is covered.

## Goals

- `Control + Shift + Space` opens one panel on the display being worked on, listing every open
  window from every display as a large preview with app icon, title, and a hint label.
- Typing a hint label focuses that window (activate its app, raise it).
- Order: visible windows, then covered windows. Inside each part, sorted by a weighted score.
- Scoring criteria and weights are named constants at the top of one file.
- A green marker on a tile shows why a window counts as active: `♪` audio, `●` content or
  title changing.
- The panel appears fast enough to feel instant (target: on screen within 100 ms of the hotkey,
  using cached previews; fresh previews swap in as they arrive).

## Non-goals

- Text filtering by title or app name (the removed switcher's behaviour).
- Mouse interaction with tiles. Keyboard only, like hints.
- A Settings screen for weights. They are code-level constants.
- Per-window audio attribution inside a multi-window app (see Audio below). A browser extension
  that reports the audible tab is a possible follow-up, not part of this work.
- A degraded icon-only switcher when Screen Recording is not granted.
- Tab-level entries. The unit is the window.
- Minimized windows and windows on another Space. Only windows on screen are listed. (Owner's
  decision. It also keeps windows that Sigil's workspace manager has minimized out of the grid,
  and avoids the phantom windows that public APIs report off screen.)

## Anti-goals

- Reading tab labels, accessibility descriptions, or other display strings to infer activity.
  The owner rejected this as fragile hard-coding.
- Asking the user to weaken a browser security setting (e.g. Chrome's "Allow JavaScript from
  Apple Events").
- Window images written to disk or to the log. Previews and samples live in memory only.
- Background tracking that is noticeable in battery or CPU. The builder must measure it; if
  idle cost is not negligible, sampling is reduced before anything else is cut.
- Hints breaking or prompting for a new permission. Hint mode must keep working on
  Accessibility alone.

## Constraints

- **Screen Recording permission** is required for the switcher (previews, content-change
  sampling, and window titles from the window server). Today Sigil holds only Accessibility.
  macOS 15 re-prompts periodically for apps that capture the screen without the system picker;
  this is an accepted cost, and its exact cadence was not verified.
- **Minimum macOS rises from 13 to 14** for the whole app. Both the single-shot window capture
  (`SCScreenshotManager`) and the audio process list (`kAudioHardwarePropertyProcessObjectList`,
  `kAudioProcessPropertyIsRunningOutput`) start at macOS 14. *(Writer's recommendation, put to
  the owner; not explicitly confirmed.)*
- **Recording indicator, to be tested first.** Periodic background capture may keep macOS's
  screen-recording indicator lit. This was not verified. The first build step is a short test
  of it. If the indicator stays on, background snapshots are dropped: previews are captured
  only when the switcher opens, the content-changing criterion and its `●` source are removed,
  and ranking uses last interaction, audio and title changes. *(Writer's proposal, put to the
  owner; not explicitly confirmed.)*
  **Result, 2026-12-11:** the owner ran the build with background capture on and the indicator
  stayed lit the whole time. `backgroundSampling` is now `false`; the fallback above is what
  ships.
- The old capture call `CGWindowListCreateImage` is unavailable in the current SDK; capture
  goes through ScreenCaptureKit.
- All input still arrives through the single `InputTap` and is routed by `InputCoordinator`;
  the panel never becomes key.
- No dependencies beyond the macOS SDK, and no private window-server calls (`CGS…`,
  `_AXUIElementGetWindow`). Where public APIs cannot tell a real window from a phantom one
  (background native tabs, helper windows), err towards leaving the window out: a listed
  window must be in the on-screen list or have an Accessibility match. *(Writer's call.)*
- Idle cost budget for the tracker: under 1 % of one core on average with about 15 windows
  open. If that needs a sampling interval longer than 3 s, the content-changing signal is not
  worth keeping and is dropped instead. *(Writer's call.)*

## Approaches

**Activity tracking**

1. *Always-on tracker (chosen).* A background component keeps, per window: last interaction,
   recent content samples, last title change. Opening the switcher only reads it. Costs a
   periodic tick; gives an instant, history-aware ranking.
2. *Measure on open.* Take two captures a few hundred ms apart when the hotkey fires. No
   background cost, but delays the panel and knows nothing about what happened a minute ago
   (which window was used before this one, which title just changed).
3. *Event-driven only (AX observers per app, no sampling).* Cheap, but cannot see content
   changing, which is one of the owner's named signals.

Chosen: 1, because the owner wants interaction history and "doing something" together, and the
panel must be instant.

**Audio attribution** (investigated on the owner's machine, 2026-12-10)

- *Process tree (chosen).* The process writing to the audio output is found through CoreAudio
  and walked up to the app that owns windows. Verified: Chrome's audio is written by one
  shared helper (`audio.mojom.AudioService`) whose parent owns all Chrome windows, so the tree
  stops at the app.
- *Tab "Audio playing" accessibility label.* Rejected by the owner as volatile.
- *AppleScript.* Chrome exposes window → tab mapping but only `id`, `title`, `URL`, `loading`
  per tab; no audio property.
- *Tab process IDs.* Not exposed outside Chrome's Task Manager, and the tab process is not the
  one writing audio; the link to the helper runs over Mach ports that cannot be inspected.
- *Browser extension (`tab.audible`).* Accurate and stable, but a separate product. Deferred.

**Layout** (mockups shown to the owner)

- One panel on the working display (chosen), a panel per display, or labels drawn on visible
  windows with previews only for hidden ones. The owner chose one panel, then asked for big
  previews in a centred multi-row grid in the style of the old Windows Alt-Tab, without group
  headings, on a lighter, more transparent, blurred background.

## Decided by the owner

- Replace the existing switcher; reuse `Control + Shift + Space`.
- Previews of every open window across all displays, in one panel on the working display.
- Multi-row grid of large previews, centred; each tile has app icon, title, hint label.
- No "Visible" / "Behind" headings.
- Green icon for activity, with a music marker for audio.
- Panel background lighter and more transparent, with blur.
- Interaction comes first in the ranking, then "doing something" signals; windows are scored on
  several weighted criteria and sorted by score; criteria and weights sit at the top of a file.
- Audio: process hierarchy only. All windows of the playing app get the audio points and last
  interaction breaks the tie.

## Design

### Which windows are listed

Normal app windows that are on screen (in the window server's on-screen list, layer 0, not
Sigil's own, at least 40×40 pt, alpha > 0), on every display. Minimized windows and windows on
another Space are not listed. Each window lands in one part:

| Part | Meaning | How decided |
|---|---|---|
| 0 Visible | On screen and enough of it is showing | Uncovered share of its area ≥ `visibleAreaThreshold` |
| 1 Covered | On screen but hidden behind other windows | On screen, below the threshold |

Occlusion is computed from the window server's front-to-back list, as
`AccessibilityScanner.visibleOnScreenWindows()` already does; that rectangle-subtraction logic
should be shared, extended to return the uncovered *share* instead of a yes/no. The existing
scanner counts any 6 pt sliver as visible; for the switcher a sliver is not "visible to the
user", hence the threshold. *(Writer's call: `visibleAreaThreshold = 0.25`.)*

### Order

Sort by, in sequence:

1. Part (0, then 1).
2. The window the user is currently in goes last within its part, so the first label always
   leads somewhere else. *(Writer's call, as Cmd-Tab does.)*
3. Score, highest first.
4. Ties: more recently interacted first, then front-to-back z-order.

### Score

`score = Σ weight × value`, every value in 0…1.

| Criterion | Weight | Value |
|---|---|---|
| Last interacted | 50 | `recencyStep ^ rank`, rank 0 = most recently used window other than the current one. `recencyStep = 0.8`. Never-used windows: 0. |
| Playing audio | 20 | 1 if the window's app is writing to an audio output, else 0 |
| Content changing | 15 | Share of the last `contentSampleWindow` samples in which the window's image differed |
| Title changed | 10 | 1 at the moment of change, fading linearly to 0 over `titleFadeSeconds` (120) |

All of these, plus `visibleAreaThreshold` and the sampling interval, are named constants at the
top of one file (suggested: `WindowScore.swift`), which also holds the pure scoring and sorting
functions. *(Weights and constants are the writer's proposal; the owner asked for the structure
and for interaction to dominate.)*

Markers: `♪` when the audio value is 1; `●` when the content value is above a small threshold
or the title value is above 0. Both may show.

### Signals

- **Last interacted.** A most-recently-used list of windows, updated when the frontmost window
  changes (app activation, and the front window of the frontmost app changing). Seeded at
  launch from z-order. Keystrokes seen by `InputTap` may be used to refresh "the front window
  was just used". Mouse clicks need no separate tap: a click on a window makes it frontmost.
- **Audio.** CoreAudio's process object list gives each process and whether it is running
  output. Each such process is walked up its parent chain to the first process that owns
  listed windows; all windows of that owner get value 1. Verified on Chrome. Helpers launched
  as XPC services have `launchd` as parent (expected for Safari/WebKit; not verified); the
  builder should resolve those through the responsible process if a public or commonly used
  route exists, otherwise such apps get no audio points. This lookup sits behind one function
  ("which windows are playing audio?") so a more precise source can replace it later.
- **Content changing.** On each tick, a small capture of every on-screen window is compared
  with the previous one (cheap perceptual difference above a noise threshold). Known limit:
  apps such as Chrome stop redrawing fully covered windows, so a covered window may read as
  unchanged; audio and title signals are unaffected. This is why the weight is below audio's.
- **Title changed.** Window titles come from the window server on the same tick (available
  once Screen Recording is granted); a change stamps the time.

The tracker runs only while Screen Recording is granted, pauses while the screen is locked or
asleep, and drops state for windows that have closed.

### Previews

- The tracker's periodic capture is kept at a size good enough to show as a tile, so the panel
  can open immediately from cache.
- On open, a fresh capture of every listed window is requested concurrently at tile
  resolution and swapped in on arrival.
- A window with no capture yet shows its app icon large in the tile until one arrives.

### Panel

- Appears on the primary display (the "Main display" of System Settings,
  `NSScreen.screens.first`), always. Other displays show nothing. That display gets only a
  faint tint behind the panel. *(Changed 2026-12-11 at the owner's request: the first build
  followed the focused display, and the owner found a panel that moves hard to keep track
  of. "Working display" elsewhere in this document now means the main display.)*
- Background: the system frosted-glass material (vibrant, behind-window blur), light and
  translucent, rounded corners, following Sigil's Light/Dark appearance setting.
- Grid: tiles flow left to right, top to bottom, rows centred. All tiles share one height;
  each tile's width follows its window's aspect ratio, clamped so very wide or very narrow
  windows stay usable. Tile height is the largest that lets every row fit inside the panel's
  maximum size (roughly 88 % of the display's width and 80 % of its height), between a maximum
  and a minimum height. If the windows do not fit at the minimum height, the lowest-ranked are
  left out and a "+N more" note is shown.
- Tile: a title line above the preview (app icon, window title truncated, then markers at the
  right end), and the hint label on the preview's top-left corner in the existing hint style.
  Untitled windows show the app name.
- Part 1 (covered) tiles are slightly dimmed. With no headings, this is the only cue for where
  the covered windows begin. *(Writer's call, shown in the mockup.)*
- Layout maths is a pure function of display size and window aspect ratios, so it can be unit
  tested like `HintBudget`.

Mockups from the session are in `.superpowers/brainstorm/53518-1796898918/content/`
(`grid-glass-v2.html` is the approved look; not committed).

### Keys

| Key | Action |
|---|---|
| `Control + Shift + Space` | Open; press again to close |
| hint letters | Focus that window |
| `Return` | Focus the first tile |
| `Delete` | Undo the last typed letter (only relevant with two-letter labels) |
| `Esc` | Cancel |

Labels are assigned in rank order from the home-row-first alphabet (`HintGenerator`'s), so the
best-ranked windows get the easiest keys. Up to 26 windows get one letter; beyond that, labels
are prefix-free as in hint mode. Every other key is swallowed while the panel is open.

### Focusing a window

As `WindowSwitcher.focus` does today: activate the app, raise the window and make it main. The
window-server window is matched to its Accessibility element by frame (the scanner's
`matchWindow` approach), with the title as a tie-breaker. If no element matches, activating
the app is the fallback.

### Permission

- Sigil does not ask for Screen Recording at launch. The first time the switcher hotkey is
  pressed without it, a small panel in the same glass style explains what is needed and
  triggers the system request; `Esc` dismisses it.
- Without the permission the tracker does not run and the switcher does not open. Hints,
  workspaces and settings are unaffected.

### Removal and docs

- Delete the text switcher's filter, numbered selection, and palette view
  (`WindowSwitcher.filter`, the body of `WindowSwitcherController`, `SwitcherView`).
- README: rewrite the "Window switcher" section, add the permission and the new minimum
  macOS, update the component table.

## Testing

- Unit tests for the pure parts: scoring and sort order (including the current-window rule and
  ties), part assignment from uncovered share, grid layout, label assignment order, audio
  owner resolution over a fake process tree.
- Manual check on the owner's three-display setup: audio playing in one Chrome window,
  a streaming Claude window, a static mail window; a minimized window and a window on another
  Space must not appear.
- Measure idle CPU with the tracker running and about 15 windows open.

## Left to the builder

- File and type breakdown, threading, and how the tracker shares the window list with the
  panel.
- Sampling interval, cached preview size, the image-difference method and its noise threshold,
  tile height limits and aspect clamps, dim levels, tint strength. Start from sensible values
  and tune against the manual check; keep them as named constants.
- Exactly how the frontmost-window change is observed.
- Whether the permission panel needs a relaunch hint after the grant.
