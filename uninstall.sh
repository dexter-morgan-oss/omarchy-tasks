#!/usr/bin/env bash
# uninstall.sh — remove the per-user install created by install.sh.
#
#   ./uninstall.sh            remove binaries, launcher entry and icon
#   ./uninstall.sh --purge    also remove the Tasks keybinding from bindings.lua
#   ./uninstall.sh --data     also delete the task store (~/.local/share/tasks)
set -euo pipefail

BIN="${HOME}/.local/bin"
PURGE=0
DATA=0
for arg in "$@"; do
  case $arg in
    --purge) PURGE=1 ;;
    --data)  DATA=1 ;;
    *) echo "usage: uninstall.sh [--purge] [--data]" >&2; exit 2 ;;
  esac
done

rm -f "$BIN/tasks-gui" "$BIN/tasks" "$BIN/taskstore.py" "$BIN/tasks-setup-user"
rm -f "$HOME/.local/share/applications/org.omarchy.tasks.desktop"
rm -f "$HOME/.local/share/icons/hicolor/scalable/apps/org.omarchy.tasks.svg"
rm -rf "$HOME/.local/share/omarchy-tasks"

# Take the bar widget out of the layout and remove its files.
SHELL_JSON="$HOME/.config/omarchy/shell.json"
if [[ -f $SHELL_JSON ]]; then
  python3 - "$SHELL_JSON" <<'PY'
import json, os, sys

path = sys.argv[1]
try:
    with open(path) as fh:
        data = json.load(fh)
except (OSError, ValueError):
    sys.exit(0)

layout = data.get("bar", {}).get("layout", {})
changed = False
for section in ("left", "center", "right"):
    items = layout.get(section)
    if not isinstance(items, list):
        continue
    kept = [item for item in items
            if not (isinstance(item, dict) and item.get("id") == "dexter.tasks")]
    if len(kept) != len(items):
        layout[section] = kept
        changed = True

if changed:
    tmp = path + ".tmp"
    with open(tmp, "w") as fh:
        json.dump(data, fh, indent=2)
        fh.write("\n")
    os.replace(tmp, path)
PY
fi
rm -rf "$HOME/.config/omarchy/plugins/dexter.tasks"
echo "Removed binaries, launcher entry, icon and bar widget."
echo "Restart the shell to unload the widget: omarchy-restart-shell"

if (( PURGE )); then
  BIND="$HOME/.config/hypr/bindings.lua"
  if [[ -f $BIND ]] && grep -q 'org.omarchy.tasks' "$BIND"; then
    cp "$BIND" "$BIND.bak.$(date +%s)"
    grep -v \
      -e '-- Tasks: minimal GUI task manager' \
      -e 'omarchy-launch-or-focus org.omarchy.tasks' \
      "$BIND" > "$BIND.tmp"
    mv "$BIND.tmp" "$BIND"
    command -v hyprctl >/dev/null 2>&1 && [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] \
      && hyprctl reload >/dev/null 2>&1 || true
    echo "Removed the Tasks keybinding (backup left next to bindings.lua)."
  fi
fi

if (( DATA )); then
  rm -rf "$HOME/.local/share/tasks"
  echo "Deleted the task store."
fi

echo "Done."
