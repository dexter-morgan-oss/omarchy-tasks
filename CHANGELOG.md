# Changelog

All notable changes to Tasks are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The bar panel is now a **compact three-column board** instead of an active-task
  list: To Do, In Progress and Done, with drag-and-drop between columns and
  drop-on-card reordering.
- Add directly to any column, with the same `!` / `.` priority markers and
  trailing due date as the full board.
- Edit a task from the panel — title, due date, priority, column — or delete it.
- Search/filter, clear completed, and keyboard shortcuts (`a`, `/`, `e`, `p`,
  `n`, `c`, `1`/`2`/`3`, `o`, `Esc`).
- `tasks update ID` for status, title, priority, due date and ordering; `tasks
  add --status` for adding straight to a column.

### Changed

- Clicking the bar icon now opens the app-like compact board; the right-click
  action still opens the full GTK window.

## [1.3.0] - 2026-12-02

### Added

- **Compact Omarchy bar panel** (`dexter.tasks`) — click the bar icon for a
  Wi-Fi/Bluetooth-style popup with quick-add, the active-task list, one-key
  completion and a shortcut to the full board.
- **Live store reload** — an open board picks up changes written by the CLI or
  the bar panel instead of overwriting them on the next save.
- Screenshots in the README (`docs/`).
- A `Makefile` (`make`, `make test`, `make install`, `make clean`).
- This changelog, plus GitHub issue/PR templates, `CONTRIBUTING.md` and
  `SECURITY.md`.

### Changed

- Install now ships and enables the bar widget; `tasks-setup-user` is still
  idempotent and repairs the widget along with the launcher and keybinding.
- Install section simplified: one primary path, alternatives collapsed.
- Copyright and maintainer name updated to **P Ragul**.

### Fixed

- Rename from a card's context menu now waits for the menu to finish closing
  before opening the editor, so the editor no longer loses focus immediately.

## [1.2.0] - 2026-10-13

### Changed

- Replaced the static shortcuts strip with a **rotating, crossfading hint
  ticker** — one tip at a time, like a game loading screen — so the board stays
  uncluttered.
- Rewrote the README around a clearer install and feature summary.

## [1.1.0] - 2026-10-13

### Added

- **Omarchy theme following** — reads the active theme's `colors.toml` and
  recolours live when you switch, with a built-in palette as fallback.
- **Undo** (`Ctrl+Z`) for Delete and Clear Done.
- **Due-date notifications** — once a day for overdue and due-today tasks.
- **Configuration** in `~/.config/omarchy-tasks/config.ini`: `font`,
  `font_size`, `follow_theme`, `notify_due`.
- A full **test suite** covering storage, the CLI, CLI/GUI interop, and the GUI
  itself (embedded checks driving its real handlers).

### Changed

- Completion is **drag-only** — no key moves a task between columns.
- Removed the Undo button; `Ctrl+Z` is the single undo entry point.
- Unified font handling; every size now derives from `font_size`.

### Fixed

- Invisible UI when the theme's foreground colour is light (e.g. Vantablack).
- Segfault when setting a due date from the card's context menu.
- The due-date popover could freeze input.
- Delete now works on the clicked card, including cards in the Done column.
- Storage hardened: atomic writes (temp file, `fsync`, `rename`), a corrupt
  store is quarantined to `tasks.json.corrupt-<stamp>` instead of overwritten,
  and task ids are re-derived from the true maximum.

## [1.0.0] - 2026-10-12

### Added

- Initial release: a three-column kanban board (**To Do · In Progress · Done**)
  as a native **GTK4** app in C, plus a zero-dependency **CLI/TUI** sharing the
  same JSON store.
- Drag to move and complete, click-empty-space or `Ctrl+N` to add, priority
  shown by title colour and a clickable dot, and due dates via right-click.
- Priority and date markers in the add box (`!` high, `.` low, trailing date).
- Per-user desktop integration: launcher entry, Omarchy menu row and the
  `Super + Shift + T` keybinding.
- An Arch `PKGBUILD`.

[Unreleased]: https://github.com/dexter-morgan-oss/omarchy-tasks/compare/v1.3.0...HEAD
[1.3.0]: https://github.com/dexter-morgan-oss/omarchy-tasks/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/dexter-morgan-oss/omarchy-tasks/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/dexter-morgan-oss/omarchy-tasks/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/dexter-morgan-oss/omarchy-tasks/releases/tag/v1.0.0
