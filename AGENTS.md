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
Keep one plugin per public GitHub repository. An optional root preview may be
`preview.png`, `.jpg`, `.webp`, or `.avif`, up to 50 MB and 40 MP; it is not
required.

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
   - use theme/style tokens (`bar.barForeground`, `bar.foreground`,
     `Commons.Color`, `Style.space()`, `Style.font.*`), never hard-coded
     geometry or colours that ignore the active theme;
   - use `bar.barForeground` for bar text/icons, especially with the
     transparent bars that are the 4.6 default. `bar.foreground` is the
     palette fallback, not the adaptive bar text colour.
5. Bar widgets must support horizontal and vertical bars and the injected
   `root.vertical`, `root.fixedEdge`, and `root.underFullscreen` state.
   Declare `acceptsUnderFullscreen: true` when the widget consumes it.
   `barWidget.defaultSection` must be one of `left`, `centerBegin`, `center`,
   `centerEnd`, `tray`, or `right`. A manifest `center` lands beside the clock
   in `centerEnd`, so a new widget never pushes the clock off centre.
6. Keep the repository marketplace-ready at its root: `manifest.json` with
   `schemaVersion: 1`, `author`, and `description`; `README.md` with install,
   usage, dependencies, and removal instructions; `LICENSE`; no symlinks.
7. Pass the Automated Security Baseline:
   - no `curl`/`wget` pipe-to-shell;
   - no unpinned `cargo install --git` or remote git execution;
   - no wildcard `NOPASSWD` sudoers rules;
   - no `/tmp` PID files for privileged control.

## Marketplace publication

- One plugin per public GitHub repository. The repository root must contain
  `manifest.json`, `README.md`, and `LICENSE`; a root preview image is optional
  (`preview.png`/`.jpg`/`.webp`/`.avif`, max 50 MB and 40 MP).
- The marketplace static check verifies the manifest, repository layout,
  Qt 6.12 `Commons.Color` qualification, and Omarchy 4.5 / 4.6+ facade
  compatibility.
- The Automated Security Baseline runs on the exact commit SHA. A listing is
  approved as `approved-and-verified`; later upstream commits show
  `Update unverified` until promoted through the verification and update flow.
- Local reference flow: clone a built-in with
  `omarchy plugin clone omarchy.clock --edit`, then run the checks below.
- Canonical upstream references:
  - Shell plugins manual:
    <https://github.com/omacom/omarchy/blob/quattro/shell/plugins/README.md>
  - `omarchy-shell.md`:
    <https://github.com/omacom/omarchy/blob/quattro/docs/omarchy-shell.md>
  - Built-in examples:
    <https://github.com/omacom/omarchy/tree/quattro/shell/plugins>

### Manifest fields

Keep `schemaVersion: 1`, a namespaced `id`, `name`, `version`, `author`,
`license`, `description`, `kinds`, `entryPoints`, and a `barWidget` block with
`displayName`, `category`, `allowMultiple`, and a valid `defaultSection`.
Do not use an `omarchy.*` id for a third-party plugin.

### Static checker limitations

The hosted marketplace check runs in a browser and inspects a capped set of
files: this repository has one QML entry (`Fluxion.qml`), while the runtime
shell scripts and backend helpers exceed the browser scan cap. A
**Partial repository scan** message is therefore expected and is not a failed
check. The hosted check is not a runtime test or a security audit; the local
commands below are authoritative for full coverage.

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
`/usr/local/libexec/fluxion/` and invoked with `pkexec` from the widget. This is
the only authentication path: never import or call another plugin's
authentication service.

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

# Literal marketplace command. /usr/bin/qmllint may be the Qt 5 build; this
# plugin keeps its QML syntax compatible so this still exits 0.
qmllint -I "$OMARCHY_PATH/shell" "$PLUGIN_DIR"/*.qml

# Qt 6 qmllint is /usr/lib/qt6/bin/qmllint. The `qs` import root maps the
# shell's Commons/Ui modules to their declared `qs.*` URIs.
tmp=$(mktemp -d)
ln -s "$OMARCHY_PATH/shell" "$tmp/qs"
/usr/lib/qt6/bin/qmllint -I "$tmp" -I /usr/lib/qt6/qml "$PLUGIN_DIR"/*.qml
rm -rf "$tmp"

# Every runtime shell script and backend helper must parse. shellcheck is
# optional but recommended when installed.
for f in "$PLUGIN_DIR"/scripts/*.sh \
         "$PLUGIN_DIR"/backend/apply \
         "$PLUGIN_DIR"/backend/install.sh \
         "$PLUGIN_DIR"/backend/limit \
         "$PLUGIN_DIR"/backend/profile-switch \
         "$PLUGIN_DIR"/backend/tlp-ownership \
         "$PLUGIN_DIR"/backend/uninstall.sh; do
  bash -n "$f"
done
command -v shellcheck >/dev/null 2>&1 && shellcheck "$PLUGIN_DIR"/scripts/*.sh "$PLUGIN_DIR"/backend/apply \
  "$PLUGIN_DIR"/backend/install.sh "$PLUGIN_DIR"/backend/limit \
  "$PLUGIN_DIR"/backend/profile-switch "$PLUGIN_DIR"/backend/tlp-ownership \
  "$PLUGIN_DIR"/backend/uninstall.sh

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
- `bar.barForeground` is used for bar text/icons (transparent 4.6 bars).
- Manifest passes the marketplace static checks: root layout, namespaced id,
  `Commons.Color`, and PluginBarApi compatibility.
- If a root preview is present, it is one of the allowed formats and within
  50 MB / 40 MP.
- README, LICENSE, manifest, and AGENTS.md are current.
- The working tree is committed and pushed.
