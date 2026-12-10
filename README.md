<p align="center">
  <img src="icon/AppIcon.svg" width="128" alt="Geminal icon">
</p>

<h1 align="center">Geminal</h1>

<h3 align="center"><i>Geminal, the grid terminal!</i></h3>

<p align="center">
  <b>A native macOS terminal that tiles.</b><br>
  Many shells in one window, arranged in a grid you control,<br>
  with autocomplete that knows your commands, flags, branches and scripts.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-13%2B-black?logo=apple">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img src="https://img.shields.io/badge/engine-SwiftTerm-blue">
  <img src="https://img.shields.io/badge/license-MIT-green">
  <img src="https://img.shields.io/badge/contributions-welcome-brightgreen">
</p>

---

## The grid

<p align="center"><img src="docs/grid.gif" alt="Opening terminals into the grid, switching layouts, zooming and removing a tile"></p>

Most terminals give you tabs *or* splits. Geminal gives you both, with no manual splitting:

- **Every terminal lives in the sidebar.** Put any of them in the grid by clicking it or dragging it in. Drag a tile back to the sidebar, or press `⌥⌘−`, and it leaves the grid but keeps running.
- **The layout follows the count.** Geminal works out every sensible arrangement for the number of tiles you have (rows, columns, and mixed ones like 2 + 1 or 3 + 3 + 3) and shows them all in the top bar. Pick one, or cycle with `⌘L` and `⇧⌘L`. It remembers your choice for each count.
- **Evenly split, freely resized.** Drag the gaps to resize tiles. Drag a tile onto another to swap or reorder them.
- **Zoom when you need focus.** `⌘↩` zooms the active tile to fill the window, and pressing it again puts it back.
- **It comes back as you left it.** Tabs, their folders, the grid and the focused tile are restored on launch.

## Autocomplete

<p align="center"><img src="docs/autocomplete.gif" alt="Suggestions for git subcommands, branches, npm scripts, ls flags and folders while typing"></p>

A drop-down under the cursor as you type, much like an editor, while the shell stays a real shell. Geminal combines several sources and ranks them by what *you* use most:

| What you type | What you get |
| --- | --- |
| A command name | Every executable on your `PATH`, plus your aliases, functions and builtins, each with its one-line description from `man` |
| The start of a past command | The matching lines from your history, most used first |
| `git `, `npm `, `docker `, `brew `… | Subcommands and flags with descriptions |
| `git checkout `, `npm run `, `make `, `ssh ` | **Live values:** your branches, `package.json` scripts, Makefile targets, ssh hosts, installed brew packages, docker containers |
| Any other tool | **zsh's own completion system** (about 1,000 tools built in, plus Homebrew's), asked in the background |
| `-` after a tool zsh doesn't know | Flags parsed from its `man` page, or as a last resort from `--help` (run in an empty folder, with no input, a time limit and a deny list) |
| A path | Files and folders, with folders only after `cd` |

`↑` `↓` move through the list, `Tab` accepts, `Return` accepts once you've moved (otherwise it runs the line as usual), and `Esc` closes it. Turn it off with `⌘;` or in Settings.

**How it reads your line:** Geminal starts zsh with a small `ZDOTDIR` of its own that loads **your own dotfiles unchanged** and then adds a few ZLE hooks. They report the buffer, cursor and folder through a private FIFO. Your `.zshrc` is never edited, and history stays in your usual file.

## Themes

<p align="center"><img src="docs/themes.gif" alt="Switching between Tokyo Night, Dracula, Catppuccin, GitHub Light, Nord and One Dark Pro"></p>

Geminal uses **VS Code themes**. Twelve popular ones are built in, including Tokyo Night (the default), Dracula, One Dark Pro, Catppuccin, Nord, Gruvbox and GitHub. Any theme extension installed in VS Code, Cursor, Windsurf or VSCodium shows up in the Theme menu automatically. You can also drop a theme `.json` into `~/.config/geminal/themes`.

## Everything else

- Tab titles show the folder, or the command while it runs
- New terminals open in the current terminal's folder
- Find in output (`⌘F`, `⌘G`, `⇧⌘G`), clear (`⌘K`), text size (`⌘+` `⌘−` `⌘0`)
- Settings window (`⌘,`) for font, size, theme, autocomplete and restore
- Fully English UI and shell environment, whatever the system language

## Install

**Download:** get `Geminal-x.y.z.zip` from the [latest release](https://github.com/rehsouna11/Geminal/releases/latest), unzip it and move `Geminal.app` to Applications. The build is universal (Apple Silicon and Intel) and runs on macOS 13 or later.

> **First launch:** Geminal isn't notarized by Apple yet, so macOS blocks the first open. Open it once, then go to **System Settings ▸ Privacy & Security** and click **Open Anyway**. Or run this once in Terminal:
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/Geminal.app
> ```

**Build from source:**

```bash
git clone https://github.com/rehsouna11/Geminal.git
cd Geminal
./build.sh            # builds Geminal.app and installs it to /Applications
```

To build without installing, use `NO_INSTALL=1 ./build.sh`. You need Xcode or the Swift 6 toolchain. `./package.sh` makes the universal release zip. Autocomplete needs zsh, the macOS default shell.

## Keyboard

| | |
| --- | --- |
| `⌘T` / `⌘W` | New / close terminal |
| `⌘1` … `⌘9` | Show tab 1–9 |
| `⌘L` / `⇧⌘L` | Next / previous layout |
| `⌘↩` | Zoom the active tile |
| `⌥⌘−` | Remove from grid (it keeps running in the sidebar) |
| `⌘\` | Toggle sidebar |
| `⌘;` | Toggle autocomplete |
| `⌘F` `⌘G` `⌘K` | Find, find next, clear |
| `⌘,` | Settings |

## Make it yours

- **Themes:** put any VS Code theme `.json` in `~/.config/geminal/themes`, then use Theme ▸ Reload Themes (`⌘R`).
- **Completions:** add or override command specs in `~/.config/geminal/completions/*.json`, in the same format as [`Resources/completions.json`](Resources/completions.json):

```json
{
  "deploy": {
    "description": "Ship it",
    "subcommands": {
      "staging": { "description": "Deploy to staging" },
      "prod":    { "description": "Deploy to production", "options": { "--dry-run": "Show what would change" } }
    }
  }
}
```

---

## 🛠 Build it with me

Geminal started as a personal tool and has grown fast. I'd love to turn it into **the** tiling terminal for macOS, and I'm looking for people who want to build it together. Every kind of help is welcome: code, design, testing, ideas, or just telling me what annoys you.

### Where help is wanted

| Area | Ideas |
| --- | --- |
| 🐚 **Shells** | bash and fish integration (autocomplete is zsh-only today) |
| ⚡ **Performance** | Metal rendering via SwiftTerm, profiling a 9-tile grid running busy jobs |
| 🧩 **Completions** | More built-in specs, smarter ranking, a "next command" suggestion |
| 🪟 **Grid** | Saved workspaces, broadcast input to several tiles, keyboard tile navigation |
| 📦 **Distribution** | Signed and notarized releases, Homebrew cask, auto-update |
| 🧪 **Quality** | Unit tests for the layout engine and completion engine, CI |
| 🎨 **Design** | The tile header, the sidebar, onboarding |

### Getting started

```bash
NO_INSTALL=1 ./build.sh && open Geminal.app
```

The code is small and plain AppKit:

| File | What's in it |
| --- | --- |
| `App.swift` | Window, sidebar, tiles, menus, the `Pane` (one terminal) |
| `Layout.swift` | Every layout for N tiles, and how they're ranked |
| `Completion.swift` | The suggestion engine, history and command index, and the drop-down |
| `Specs.swift` | Command specs, live generators, zsh capture, man and `--help` parsing |
| `Shell.swift` | The zsh integration (ZDOTDIR wrapper and FIFO) |
| `Theme.swift` | VS Code theme loading and the built-in themes |
| `Settings.swift` | Preferences and the Settings window |

Some tools make the dev loop fast:

- `GEMINAL_SUGGEST="git ch" ./Geminal.app/Contents/MacOS/Geminal` prints the suggestions for a line and exits.
- `GEMINAL_SNAPSHOT=/tmp/shot.png GEMINAL_TABS=4 GEMINAL_TILED=3 ./Geminal.app/Contents/MacOS/Geminal` saves a picture of the window and exits.
- `./demo/record.sh` re-records the GIFs in this README, using a throwaway project, prompt and history.

### How we work

- Open an issue before a big change, so we can agree on the direction first.
- Add a line under **Unreleased** in [`CHANGELOG.md`](CHANGELOG.md) with each change.
- Commit messages start with a type: `feat:`, `fix:`, `chore:`, `docs:`.
- `./version.sh` shows what's unreleased, and `./version.sh minor` cuts a release.

Pick something from the table, open an issue saying you're on it, and let's talk. 🙌

---

## Credits

- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) by Miguel de Icaza (MIT), the terminal engine
- The authors of the VS Code themes Geminal ships with
- zsh's completion system, which does the heavy lifting for thousands of tools

## License

[MIT](LICENSE). Use it, change it, ship it; just keep the notice.
