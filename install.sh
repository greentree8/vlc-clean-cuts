#!/usr/bin/env bash
# Clean Cuts installer for macOS and Linux.
#   ./install.sh             install / update
#   ./install.sh --uninstall remove
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ENTRY='luaintf{intf=cleancuts_intf}'
VERSION="$(awk -F'"' '/^M\.VERSION = / { print $2; exit }' "$HERE/lua/modules/cleancuts.lua")"

case "$(uname)" in
  Darwin)
    LUA="$HOME/Library/Application Support/org.videolan.vlc/lua"
    RC="$HOME/Library/Preferences/org.videolan.vlc/vlcrc"
    ;;
  *)
    if [ -d "$HOME/.var/app/org.videolan.VLC" ]; then            # Flatpak
      LUA="$HOME/.var/app/org.videolan.VLC/data/vlc/lua"
      RC="$HOME/.var/app/org.videolan.VLC/config/vlc/vlcrc"
    elif [ -d "$HOME/snap/vlc" ]; then                           # Snap
      LUA="$HOME/snap/vlc/current/.local/share/vlc/lua"
      RC="$HOME/snap/vlc/current/.config/vlc/vlcrc"
    else
      LUA="${XDG_DATA_HOME:-$HOME/.local/share}/vlc/lua"
      RC="${XDG_CONFIG_HOME:-$HOME/.config}/vlc/vlcrc"
    fi
    ;;
esac

if pgrep -xi vlc >/dev/null 2>&1; then
  echo "Please quit VLC first (it rewrites its settings file when it closes), then run this again."
  exit 1
fi

FILES=(modules/cleancuts.lua intf/cleancuts_intf.lua extensions/cleancuts.lua)

# Remove our entry from the extraintf= line (if present).
remove_entry() {
  [ -f "$RC" ] || return 0
  python3 - "$RC" "$ENTRY" <<'PY' 2>/dev/null || sed -i.bak "/^extraintf=/s/:\{0,1\}luaintf{intf=cleancuts_intf}//" "$RC"
import sys
rc, entry = sys.argv[1], sys.argv[2]
lines = open(rc, encoding="utf-8", errors="surrogateescape").read().split("\n")
out = []
for l in lines:
    if l.startswith("extraintf="):
        parts = [p for p in l[len("extraintf="):].split(":") if p and p != entry]
        l = "extraintf=" + ":".join(parts)
    out.append(l)
open(rc, "w", encoding="utf-8", errors="surrogateescape").write("\n".join(out))
PY
}

if [ "${1:-}" = "--uninstall" ]; then
  for f in "${FILES[@]}"; do rm -f "$LUA/$f"; done
  remove_entry
  echo "Clean Cuts removed. (Your filters and settings are kept in the VLC data folder under 'cleancuts'.)"
  exit 0
fi

echo "Installing Clean Cuts into: $LUA"
for f in "${FILES[@]}"; do
  mkdir -p "$LUA/$(dirname "$f")"
  cp "$HERE/lua/$f" "$LUA/$f"
done

# Turn on the background script: extraintf=...:luaintf{intf=cleancuts_intf}
mkdir -p "$(dirname "$RC")"
touch "$RC"
# Keep the very first backup (the settings from before Clean Cuts).
[ -e "$RC.cleancuts-backup" ] || cp "$RC" "$RC.cleancuts-backup"
if grep -q "intf=cleancuts_intf" "$RC"; then
  ALREADY=1
elif grep -q '^extraintf=..*' "$RC"; then
  sed -i.tmp "s/^extraintf=\(..*\)$/extraintf=\1:$ENTRY/" "$RC" && rm -f "$RC.tmp"
elif grep -q '^extraintf=$' "$RC"; then
  sed -i.tmp "s/^extraintf=$/extraintf=$ENTRY/" "$RC" && rm -f "$RC.tmp"
elif grep -q '^#extraintf=' "$RC"; then
  # VLC's default file lists the option commented out inside [core]; enable it there.
  awk -v e="$ENTRY" '!done && /^#extraintf=/ {print "extraintf=" e; done=1; next} {print}' "$RC" > "$RC.tmp" && mv "$RC.tmp" "$RC"
else
  printf '\n[core]\nextraintf=%s\n' "$ENTRY" >> "$RC"
fi
if [ -n "${ALREADY:-}" ]; then
  echo "Background script already enabled in $RC."
else
  echo "Enabled the background script in $RC (backup: $RC.cleancuts-backup)."
fi
echo
echo -e "Done! Start VLC, play a video, then open the Clean Cuts window:\n  Mac: VLC menu > Extensions > Clean Cuts     Linux: View > Clean Cuts"
echo "Installed Clean Cuts v$VERSION."
