# Changelog

Versions follow MAJOR.MINOR.PATCH. Add one line per change under Unreleased while working;
`./version.sh patch|minor|major` turns it into the next version, commits and tags it.

## Unreleased

## 0.7.0 — 2026-12-11

**Geminal, the grid terminal!** (formerly GridTerm). Settings, saved tabs and `~/.config/gridterm` carry over on first launch.

### Autocomplete
- A drop-down under the cursor while typing (View ▸ Autocomplete, ⌘;): ↑ ↓ to move, Tab to pick, Return picks after moving, Esc to close
- Commands on your PATH with their man-page description, plus aliases, functions, builtins and past commands
- Subcommands and flags with descriptions for git, gh, npm, yarn, pnpm, bun, brew, docker, kubectl, swift, cargo, go, pip, ssh and more
- Live values: git branches, remotes, tags and changed files; package.json scripts; Makefile targets; ssh hosts; brew packages; docker containers and images
- Everything zsh can complete, from zsh's own completion system, asked in the background
- Flags for any other tool from its man page, or as a last resort from `--help` (run in an empty folder, no input, 1.5 s limit, never for tools like rm or dd)
- Files and folders, with folders only after cd
- Your own command specs in `~/.config/geminal/completions/*.json`
- The zsh integration loads your own dotfiles unchanged and keeps history in your usual file

### Grid and terminals
- All layouts for the current count shown at once in the top bar, in the theme's text color; 3 × 3 is the default for nine tiles
- Tabs reopen with their folders, grid and focus as you left them
- Tab titles show the folder, or the command while it runs
- New terminals open in the current terminal's folder
- Find in output (⌘F, ⌘G, ⇧⌘G, ⌘E), clear (⌘K), text size (⌘+ ⌘− ⌘0)
- Remove from Grid moved to ⌥⌘− (⌘− now makes text smaller)

### App
- Settings window (⌘,): font, size, theme, where new terminals open, autocomplete, restore
- Tokyo Night is the theme on first launch
- App icon
- Universal download (Apple Silicon and Intel) on GitHub Releases
- MIT license, README with GIFs and a contributor guide

## 0.6.0 — 2026-12-10
- Release script turns Unreleased into a version, builds, commits and tags in one step

## 0.5.0 — 2026-12-10
- Rows and columns follow the number of tiles: every arrangement for that count, remembered per count
- Next / previous layout with ⌘L and ⇧⌘L

## 0.4.0 — 2026-12-10
- Collapsible tab sidebar (⌘\): every terminal lives there
- Drag tabs into the grid, drag tiles back out; tiles keep running outside the grid
- Swap tiles by dragging one onto another; ⌘1–⌘9 shows a tab

## 0.3.0 — 2026-12-10
- Theme engine reading VS Code color themes
- Built-in community themes, themes from installed VS Code extensions, and a themes folder

## 0.2.0 — 2026-12-10
- English interface and English shell sessions
- Reliable tile layout with draggable gaps

## 0.1.0 — 2026-12-10
- First version: terminals in a grid, zoom and close per tile
