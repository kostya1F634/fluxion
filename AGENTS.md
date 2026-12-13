# Agent requirements for Fluxion

Fluxion is a third-party Omarchy shell plugin. These rules are mandatory for
every change and are checked before a release.

## Identity and layout

- Plugin ID: `io.github.kostya1f634.fluxion`
- Install path: `~/.config/omarchy/plugins/io.github.kostya1f634.fluxion/`
- Manifest entry point: `Fluxion.qml`
- Kind: `bar-widget`
- `barWidget.defaultSection`: `right`
- User settings: `~/.config/fluxion.json`
- Backend helpers: `/usr/local/libexec/fluxion/`
- Polkit policy: `io.github.kostya1f634.fluxion.policy`

The repository root is the plugin root and must stay marketplace-ready:
`manifest.json`, `README.md`, `LICENSE`, `.gitignore`, and no symlinks.

## Before writing code

1. Inspect the installed Omarchy runtime so the plugin matches the exact
   version:
   - read `$OMARCHY_PATH/docs/omarchy-shell.md` when present;
   - read `$OMARCHY_PATH/shell/Ui/PluginBarApi.qml`;
   - inspect the closest built-in plugin under `$OMARCHY_PATH/shell/plugins/`
     as a structural reference;
   - check `omarchy --version` and `cat /usr/share/omarchy/version`.
2. Read `shell/plugins/README.md` and the bar documentation for the installed
   version.
3. Check `manifest.json` against the current schema before adding fields.

The packaged docs file may be absent (Omarchy 4.6.1 here ships without
`/usr/share/omarchy/docs/`); in that case use the docs for the matching Omarchy
release and the installed shell README, but never skip the `PluginBarApi.qml`
and built-in plugin inspection.

## Omarchy 4.5 / 4.6+ and Marketplace rules

1. Build inside `~/.config/omarchy/plugins/<id>/` with a unique lowercase
   namespaced ID (for example `io.github.<username>.<plugin-name>`), never an
   `omarchy.*` ID.
2. Keep the plugin inside `omarchy-shell`; never start a second Quickshell
   process.
3. Expect capability-scoped third-party facades (`PluginBarApi`) and lazy
   service-before-widget loading. Do not rely on direct host `Bar`/`Shell`
   internals, another plugin's live service, or authentication services.
4. Use Qt 6.12-safe imports:
   - `import qs.Commons as Commons` for the palette;
   - always write palette access as `Commons.Color.*`;
   - unqualified `Style`, `Util`, and `Border` are allowed;
   - use theme/style tokens (`bar.foreground`, `bar.barForeground`,
     `Commons.Color`, `Style.space()`, `Style.font.*`), never hard-coded
     geometry or colours that ignore the active theme.
5. Bar widgets must support horizontal and vertical bars and the injected
   `root.vertical`, `root.fixedEdge`, and `root.underFullscreen` state.
   Declare `acceptsUnderFullscreen: true` when the widget consumes it.
   `barWidget.defaultSection` must be one of `left`, `centerBegin`, `center`,
   `centerEnd`, `tray`, or `right`.
6. Keep the repository marketplace-ready at its root: `manifest.json` with
   `schemaVersion: 1`, `author`, and `description`; `README.md` with install,
   usage, dependencies, and removal instructions; `LICENSE`; no symlinks.
7. Pass the Automated Security Baseline:
   - no `curl`/`wget` pipe-to-shell;
   - no unpinned `cargo install --git` or remote git execution;
   - no wildcard `NOPASSWD` sudoers rules;
   - no `/tmp` PID files for privileged control.

## PluginBarApi boundaries

- A third-party widget receives the scoped `bar` façade, not the host `Bar`.
- Use only documented façade members: `foreground`, `barForeground`,
  `background`, `urgent`, `fontFamily`, `position`, `vertical`, `barSize`,
  `run`, `showTooltip`, `hideTooltip`, `requestPopout`, `releasePopout`,
  `moduleWidgets`.
- Persist bar settings through `bar.run("omarchy bar set ...")`, with
  `Util.shellQuote()` for values and `--json` for booleans, numbers, and
  arrays. Never call `bar.shell`, `bar.shell.updateEntryInline`, or another
  host object.
- Tooltips and popouts go through the façade methods only.

## Privileged helpers

Root-only work stays in reviewed scripts under `backend/`, installed into
`/usr/local/libexec/fluxion/` and invoked with `pkexec` from the widget:

- helper arguments are validated;
- configuration paths are restricted to `~/.config/fluxion.json`;
- privileged scripts do not download or execute third-party code;
- temporary state uses runtime or state directories, never `/tmp` PID files;
- removing the plugin removes its udev, logind/sleep, polkit, and helper files.

## Required checks

Run all of these and fix every error before finishing:

```bash
PLUGIN_DIR="$HOME/.config/omarchy/plugins/io.github.kostya1f634.fluxion"
OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}"

omarchy plugin validate "$PLUGIN_DIR"

# Qt 6 qmllint is /usr/lib/qt6/bin/qmllint. The `qs` import root maps the
# shell's Commons/Ui modules to their declared `qs.*` URIs.
tmp=$(mktemp -d)
ln -s "$OMARCHY_PATH/shell" "$tmp/qs"
/usr/lib/qt6/bin/qmllint -I "$tmp" -I /usr/lib/qt6/qml "$PLUGIN_DIR"/*.qml
rm -rf "$tmp"

omarchy-shell shell rescanPlugins
omarchy plugin list --json | jq '.[] | select(.id == "io.github.kostya1f634.fluxion")'
```

`/usr/bin/qmllint` can be the Qt 5 build on this machine and cannot parse Qt 6
QML; use `/usr/lib/qt6/bin/qmllint` as above and keep `.qmllint.ini` current.

Also check:

```bash
find "$PLUGIN_DIR" -type l -not -path '*/.git/*'   # must print nothing
git status --short
git log --oneline -5
```

## Definition of done

- `omarchy plugin validate` passes.
- Qt 6 `qmllint` passes with the temporary `qs` import root and the repo
  `.qmllint.ini`.
- `omarchy-shell shell rescanPlugins` and `omarchy plugin list --json` show the
  plugin with id `io.github.kostya1f634.fluxion`, name `Fluxion`, enabled.
- New bar settings keep their JSON types (`true`/`false`, numbers, arrays).
- Horizontal and vertical bars are checked visually.
- README, LICENSE, manifest, and AGENTS.md are current.
- The working tree is committed and pushed.
