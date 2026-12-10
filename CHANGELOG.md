# Changelog

Versions follow MAJOR.MINOR.PATCH. Add one line per change under Unreleased while working;
`./version.sh patch|minor|major` turns it into the next version, commits and tags it.

## Unreleased
- Universal release build (Apple Silicon and Intel) with `./package.sh`; download from GitHub Releases
- MIT license
- README with GIFs of the grid, autocomplete and themes; `demo/record.sh` re-records them with a throwaway project
- Window snapshots now include terminal contents
- Tokyo Night is the theme on first launch
- Renamed to Geminal; settings, saved tabs and ~/.config/gridterm carry over
- Settings window (⌘,): font, size, theme, where new terminals open, autocomplete, reopening tabs
- Tabs reopen with their folders, grid and focus as you left them
- Tab titles show the folder, or the command while it runs
- New terminals open in the current terminal's folder
- Find in output (⌘F, ⌘G, ⇧⌘G, ⌘E)
- Clear (⌘K); text size ⌘+ ⌘− ⌘0
- Remove from Grid moved to ⌥⌘− (⌘− now makes text smaller)
- Autocomplete drop-down while typing (View ▸ Autocomplete, ⌘;): commands on the PATH with their man-page description, aliases, functions, builtins, past commands and files/folders
- ↑ ↓ to move, Tab to pick, Return picks after moving, Esc to close
- zsh integration loads your own dotfiles unchanged and keeps history in your usual file
- Subcommands and flags with descriptions for git, gh, npm, yarn, pnpm, bun, brew, docker, kubectl, swift, cargo, go, pip, ssh and more
- Live values: git branches, remotes, tags and changed files; package.json scripts; Makefile targets; ssh hosts; installed brew packages; docker containers and images
- Any command zsh can complete is covered: GridTerm asks zsh's own completion system (about 1,000 tools built in, plus Homebrew's) in the background
- Flags for any other command are read from its man page, and as a last resort from `--help` (run in an empty folder, no input, stopped after 1.5 s; never for tools like rm or dd)
- Add your own command definitions in ~/.config/gridterm/completions/*.json (Theme ▸ Reload Themes reloads them)
- App icon
- 3 × 3 is the default for nine tiles; even grids are preferred
- All layouts shown at once in the top bar (no menu), in the theme's text color
- Every build installs itself into /Applications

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
