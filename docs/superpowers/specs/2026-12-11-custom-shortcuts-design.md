# Customisable shortcuts — design

Date: 2026-12-11. Status: approved by the owner in conversation ("I agree with the calls you
have made, let's get on with this").

## Intent

Sigil's shortcuts are hard-coded. The owner wants to set them: Sigil provides defaults, the user
may change each one to anything, and Sigil swallows the chosen combination so the app underneath
never sees it. Choosing a combination that an app also uses is the user's responsibility.

## Goals

- A **Shortcuts** group in Sigil Settings with one row per function: Hints, Window switcher,
  Workspaces. Each row shows the current shortcut, a Record button and a Reset button.
- Changes apply immediately, without a relaunch, and persist in `UserDefaults`.
- Workspaces gets a shortcut for the first time. It opens a **picker**: a glass panel listing
  the saved workspaces of every display, each with a letter; typing the letter switches that
  display to that workspace. (Owner's choice was put as picker vs. cycle; the writer's pick,
  the picker, was accepted with the other calls.)

## Non-goals

- A row for Visual mode (switched off; keeps its fixed shortcut).
- Shortcuts for save / update / delete workspace; these stay in the menu.
- Shortcuts without a letter/key (modifier-only), mouse buttons, key sequences.

## Anti-goals

- Sigil must not refuse a combination because an app or macOS uses it.
- A recorded shortcut must never make a plain key untypeable, and two functions must never
  share one shortcut (the second would be dead).

## Decisions (agreed)

- A shortcut needs at least one of Control, Option, Command. Shift alone is not enough.
- A combination already used by another Sigil function is refused; the row says which.
- Defaults: Hints `⌃⌥Space`, Window switcher `⌃⌥Tab`, Workspaces `⌃⌥W` (Option added on
  2026-12-11 so the defaults do not take over terminal, browser and editor shortcuts). Before
  that: `⌃Space`, `⌃Tab`, `⌃W`. (First build shipped
  `⌃⇧Space` and `⌃⇧W`; on 2026-12-11 the owner asked for the shortcuts they had set to become
  the defaults.)
- Visual mode's fixed `⌃⌥⌘Space` is not reserved while Visual mode is switched off.

## Approaches

1. *Match in the existing event tap (chosen).* `InputCoordinator` already sees every key and
   consumes the two fixed hotkeys. Replace the fixed comparisons with a lookup in
   `SigilSettings`. Recording also goes through the tap: while a row is recording, the next
   key press is handed to the recorder and consumed, so a combination that is currently a
   Sigil hotkey can be recorded too.
2. *Carbon `RegisterEventHotKey`.* Standard for global hotkeys, but a second input path next
   to the tap, and the modes still need the tap for typing.
3. *A third-party recorder library.* The project has no dependencies; not worth one.

## Design

- `Shortcut` (new file): key code, modifier set (control/option/command/shift), and the key's
  display name captured when recorded. `matches(stroke)` compares the key code and exactly
  those four modifiers. `display` renders `⌃⌥⇧⌘` + key name.
- `ShortcutAction`: `.hints`, `.switcher`, `.workspaces`, each with a title and a default.
- `SigilSettings`: `shortcut(for:)`, `setShortcut(_:for:) -> ShortcutChange` (`.saved`,
  `.needsModifier`, `.usedBy(action)`), `resetShortcut(for:)` (refused the same way if the
  default is taken), `action(matching:)`. Values are cached in memory because the tap reads
  them on every key press.
- `InputCoordinator.route`: recording capture first, then active modes, then
  `settings.action(matching:)`.
- Workspace picker: `WorkspacePickerController` (idle/active, same key handling as the
  switcher: letters, Delete, Esc or the shortcut again closes) and a small glass panel on the
  main display. Rows are grouped under display names, the active workspace is ticked. With no
  workspaces saved it says so and points to the menu. Switching reuses
  `WorkspaceMenuController`'s existing switch path (busy flag, transition overlay, alert).
- Settings: three rows; Record turns the button into "Press shortcut…" (Esc cancels); a
  refused combination shows the reason under the row.

## Left to the builder

Row layout details, wording of the refusal lines, panel metrics.

## Testing

Unit tests: matching (exact modifiers, other flag bits ignored), display strings, defaults,
persistence, modifier rule, conflict rule, reset, picker row building and labels. The Settings
recorder and the picker panel need a look in the running app.
