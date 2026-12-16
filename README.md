# Omawrite Reader

**An unofficial fork of [Omawrite](https://github.com/omacom/omawrite)** ("Write" in
Omarchy) that adds a read mode. It is not affiliated with, endorsed by, or supported by
Omarchy or the Omawrite authors. Please report problems with this fork
here, not upstream.

Based on Omawrite **v0.7.9** (`7c794f2`). Everything below "Original README" is the
upstream documentation, updated only where this fork changes behaviour.

## What this fork changes

- **Read mode.** `Ctrl+E`, or the book icon in the footer, switches between the Markdown
  source and a rendered view. Rendering uses [md4c](https://github.com/mity/md4c), which
  passes raw HTML through, so documents written partly or wholly in HTML display
  properly. Qt's own Markdown import drops raw HTML.
- **Files open in read mode.** Opening a file that has content shows it rendered. New and
  empty documents, and files opened while Find is open, start in edit mode.
- **Editing in read mode.** The first edit in read mode asks for confirmation, because
  read-mode edits are written back to the file as **plain Markdown**. That conversion
  removes HTML formatting such as font sizes and colours. One `Ctrl+Z` in edit mode
  restores the previous text.
- **Printing.** Print lays out the same rendering as read mode, so HTML documents no
  longer print as a blank page.
- **Not changed:** *Copy as HTML* still uses Qt's Markdown import.
- **Vaults.** Write can open a folder of notes, such as an Obsidian vault, and
  works on the same files alongside Obsidian:
  - A **file tree** on the left (`Ctrl+Shift+E`) with word counts for notes and
    folders, plus a right-click menu: new note, new folder, open in a new tab,
    open in Obsidian, and move to trash.
  - **Vault search** (`Ctrl+Shift+F`) across every note, with the matching lines.
    Clicking a line opens the note with the match selected.
  - A **quick switcher** (`Ctrl+O`) that finds notes by fuzzy name, or creates one
    (`Shift+Enter`). `Ctrl+Shift+O` is the file dialog, and `Ctrl+N` or `Ctrl+T` asks for a new
    note's name (`Ctrl+Shift+N` opens a new window).
  - **Tabs**: `Ctrl+T` opens a new tab (note), `Ctrl+Tab` and `Ctrl+Shift+Tab` move between them and `Ctrl+W`
    closes one. `Alt+Left` and `Alt+Right` go back and forward. Tabs are
    remembered for each vault.
  - **`[[Wikilinks]]`** are highlighted in edit mode and clickable in read mode
    (`Ctrl+click` follows one in edit mode). Typing `[[` suggests note names. Links
    to headings (`[[Note#Heading]]`) and aliases (`[[Note|text]]`) work, and a link
    to a missing note creates it where `.obsidian/app.json` puts new notes.
  - A right sidebar (`Ctrl+Shift+B`) with the note's **outline**, its **backlinks**
    and outgoing links, and its **properties** (YAML frontmatter). Read mode hides
    the frontmatter, and read-mode edits keep it and the wikilinks as written.
  - The footer adds **backlink and character counts**.
  - **Bookmarks** and **Recent Files** live in the left sidebar. Right-click
    a note or PDF in the file tree to bookmark it.
  - The **Outline** can insert a linked **Table of Contents** into a note.
  - **Templates** inserts Markdown from the vault's Templates folder. Use
    `{{title}}`, `{{date}}` and `{{time}}` to fill in those values at insertion.

  - **Tasks and Calendar** are in the left sidebar. Tasks lists Markdown checkboxes
    across the vault, including due dates marked with 📅. Calendar opens existing
    daily notes and creates a daily note on request.

  **Table Tools** in the footer inserts, formats and extends Markdown tables.
  In edit mode, Tab and Shift+Tab move between cells.

  PDFs open in a read-only viewer in Write, with page navigation and zoom.

  A file inside an Obsidian vault opens that vault automatically. `omawrite FOLDER`
  opens a folder as a vault, and the last vault comes back on the next start.
  Indexing happens in the background and follows changes on disk. Links resolve
  as Obsidian resolves them, with one difference: a path whose folders have since
  moved still finds the note by name. Renaming a note does not update links to it.
  The vault's tests are in `tests/vault_tests.cpp`.

Upstream removed an earlier preview mode in
[`ad65d2f`](https://github.com/omacom/omawrite/commit/ad65d2f) ("Replace preview with
footer file controls"). This fork brings back a different read mode for people who want
one. It is not meant as a criticism of that decision.

## Installing this fork

Installing it doesn't touch the `omawrite` package. It installs a copy for your user
that takes over the "Write" launcher entry and opening Markdown files:

```sh
bin/build
install -Dm755 build/omawrite ~/.local/bin/omawrite
sed "s|^Exec=omawrite %f|Exec=$HOME/.local/bin/omawrite %f|" \
  /usr/share/applications/omawrite.desktop > ~/.local/share/applications/omawrite.desktop
```

To go back to the packaged Omawrite:

```sh
rm ~/.local/bin/omawrite ~/.local/share/applications/omawrite.desktop
```

Updates to the `omawrite` package don't reach this copy; rebuild from this repository
to update it. Building also needs `md4c` and the Qt PDF Quick module. On Arch,
`qt6-base` depends on `md4c` and `qt6-webengine` supplies Qt PDF Quick.

### Automatic updates (optional)

[`contrib/auto-update/`](contrib/auto-update) has a script and a weekly systemd user
timer that keep this fork current with Omawrite releases. When Omawrite tags a new
release, the script merges it into `reader-mode` in a separate worktree, builds it, and
runs the full test suite. It installs the result and moves the branch forward **only if
the merge is clean and every test passes**. Otherwise it changes nothing and sends a
desktop notification. It never pushes anywhere. It expects this repository at
`~/src/omawrite` with Omawrite as the `upstream` remote, on the `reader-mode` branch
with no uncommitted changes.

```sh
git remote add upstream https://github.com/omacom/omawrite.git
install -Dm755 contrib/auto-update/omawrite-reader-update ~/.local/bin/omawrite-reader-update
cp contrib/auto-update/omawrite-reader-update.{service,timer} ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now omawrite-reader-update.timer
```

The log is at `~/.local/state/omawrite-reader/update.log`. To turn it off:
`systemctl --user disable --now omawrite-reader-update.timer`.

## How this fork was made

The changes in this fork were written with the help of Claude, an AI assistant made by
Anthropic, and are marked as co-authored in the commit history. They are covered by
the project's offscreen Qt test suite (`bin/test`), with new tests for read mode,
the Markdown conversion and printing, and were checked by hand on real documents.

## License and credits

Omawrite is © 2026 David Heinemeier Hansson and contributors, released under the
[MIT License](LICENSE). This fork keeps that license and notice, and its changes are
released under the same terms. The bundled IBM Plex Mono font remains under the
[SIL Open Font License 1.1](fonts/OFL.txt). md4c is linked dynamically and is
MIT-licensed. "Omarchy" and "Omawrite" are names of their respective owners, used here
only to say where this fork comes from.

---

## Original README


A dead-simple Markdown writing app built with Qt Quick and C++ that automatically follows system dark/light mode.

<img width="2948" height="3227" alt="screenshot-2026-06-23_15-24-08" src="https://github.com/user-attachments/assets/4e930c0d-edda-4046-b444-a59eff523329" />
<img width="2948" height="3227" alt="screenshot-2026-06-23_15-23-23" src="https://github.com/user-attachments/assets/8ced7c26-961b-4ded-b263-84403001a951" />


## Install

*(This installs the original Omawrite, not this fork; see "Installing this fork" above.)*

Install via the Omarchy Package Repository via the `omawrite` package. It's installed by default in new installations of Omarchy (from Quattro forward).

## Command line

`omawrite` opens an empty document and `omawrite FILE` opens a Markdown file.
`omawrite --help` answers in the terminal without opening a window.

## Shortcuts

- `Ctrl+S` saves. Unsaved documents use the XDG desktop portal file picker.
- `Ctrl+Shift+S` saves as.
- `Ctrl+O` opens a Markdown file through the portal picker.
- `Ctrl+P` opens the system print dialog.
- `Ctrl+N` opens a new Omawrite window.
- `Ctrl+Z`, `Ctrl+Shift+Z`, and `Ctrl+Y` handle undo and redo.
- `Super+F` toggles fullscreen. Qt maps this key as `Meta+F`.
- `Ctrl+F` searches the document. Use `Enter` or `Ctrl+G` for the next match and `Shift+Enter` for the previous match.
- `Ctrl+H` opens find and replace.
- `Ctrl+B`, `Ctrl+I`, and `Ctrl+Shift+X` toggle bold, italic, and strikethrough Markdown. `Ctrl+K` inserts a link.
- `Ctrl+=` and `Ctrl+-` change the text size, `Ctrl+0` returns to the default.
  `Ctrl+scroll` does the same.
- `Ctrl+E` switches between edit mode and read mode, which shows the document
  rendered, raw HTML included. The first edit in read mode asks first, since
  read-mode edits are saved back as plain Markdown.
- `Ctrl+Shift+C` copies the rendered document as HTML, with plain text as a fallback.
- `Ctrl+?`, `Ctrl+/`, or `F1` shows the keyboard shortcut reference.
- In the unsaved-changes dialog, `C`, `D`, and `S` choose Cancel, Discard, and Save, with or without `Alt`. `Escape` cancels.

Once a document has been saved to a file, edits are auto-saved to that file a
moment after you stop typing, so `Ctrl+S` is rarely needed. Untitled drafts are
never auto-saved — they wait for an explicit save so Omawrite never picks a file
name for you. Unsaved drafts are recovered after an abnormal exit. Omawrite also
watches open files and warns before an external change can replace local work;
auto-save pauses until you reload, keep your version, or save. A recovered draft
is never auto-saved over its file — save it to keep it.

The font button in the footer picks the writing font from any installed text font,
and Omawrite remembers the choice. IBM Plex Mono is the default.

Text follows the desktop text size — `omarchy display text size`, or GNOME's
`text-scaling-factor` — and re-flows without a restart. The default of 12px leaves
Omawrite at the size it is designed around; larger and smaller sizes scale from there.
`Ctrl+=`, `Ctrl+-`, and `Ctrl+scroll` set your own size on top of that, from 50% to
300% in browser-sized steps. It is remembered for the next window you open.

Omawrite speaks the language picked under Omarchy's Setup > Language and switches with it, without a restart. Right-to-left languages mirror the window. The translations live in `src/i18n/`, one JSON file per language keyed by the English text, and `src/i18n/en.json` lists every string to translate.

## Requirements

- Qt 6: `qt6-base` and `qt6-declarative` (which includes Qt Quick Controls)
- `md4c` (this fork's read mode and printing)
- `xdg-desktop-portal` and a portal backend

The IBM Plex Mono font is bundled under the SIL Open Font License 1.1; see
`fonts/OFL.txt`. The font is copyright IBM Corp.

## Build

For a local build, install the Qt requirements above, a C++17 compiler such as `gcc`, `cmake`, and `make`. `bin/build` configures and builds into `build/`, and `bin/test` builds and runs the Qt test suite through `ctest`.

```sh
./bin/test
./build/omawrite
```

`bin/test` runs the Qt test suite with the offscreen platform, so it does not
require an active graphical session. To open a file with the local build:

```sh
./build/omawrite path/to/document.md
```
