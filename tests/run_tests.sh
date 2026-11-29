#!/usr/bin/env bash
# Runs the Clean Cuts tests inside a real (headless) VLC, using a throwaway home folder.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${VLC:-}" ]; then
  if [ -x /Applications/VLC.app/Contents/MacOS/VLC ]; then VLC=/Applications/VLC.app/Contents/MacOS/VLC; else VLC=vlc; fi
fi
TMP="$(mktemp -d)"
export HOME="$TMP/home"
case "$(uname)" in
  Darwin) UD="$HOME/Library/Application Support/org.videolan.vlc" ;;
  *) UD="$HOME/.local/share/vlc" ;;
esac
mkdir -p "$UD/lua"
cp -R "$ROOT/lua/." "$UD/lua/"
cp "$ROOT"/tests/cc_*.lua "$UD/lua/intf/"

MEDIA_DIR="$TMP/media"
export CC_HASH="$(python3 "$ROOT/tests/make_media.py" "$MEDIA_DIR")"
export CC_MEDIA="$MEDIA_DIR/Test.Show.S01E02.wav"
export CC_RESULTS="$TMP/results.txt" CC_PLAYLOG="$TMP/play.log"
export CC_EXT="$UD/lua/extensions/cleancuts.lua" CC_DATA="$UD/cleancuts"
: > "$CC_RESULTS"

TO=""; command -v timeout >/dev/null && TO="timeout 120"
# A dummy audio output keeps runs deterministic (headless VLC can stall after seeking
# when it plays through a real macOS audio device).
run() { $TO "$VLC" --no-media-library --aout=dummy "$@" >>"$TMP/vlc.log" 2>&1 || true; }

echo "Unit tests…";       run -I luaintf --lua-intf=cc_unit
echo "Extension tests…";  run -I dummy --extraintf "luaintf{intf=cc_ext_test}" "$CC_MEDIA"

# Playback test: a filter file next to the video, filtering everything.
rm -rf "$CC_DATA/library" "$CC_DATA/settings.json"
cat > "$MEDIA_DIR/Test.Show.S01E02.cleancuts.json" <<'JSON'
{ "format": "cleancuts", "version": 1, "title": "Test Show", "season": 1, "episode": 2,
  "events": [
    { "start": 10, "end": 20, "action": "skip", "category": "violence" },
    { "start": 25, "end": 28, "action": "mute", "category": "other" } ] }
JSON
echo "Playback tests…"
run -I dummy --extraintf "luaintf{intf=cleancuts_intf}:luaintf{intf=cc_play_probe}" --start-time=8 --rate=2 "$CC_MEDIA"
python3 "$ROOT/tests/check_playback.py" "$CC_PLAYLOG" "$CC_DATA" >> "$CC_RESULTS" 2>&1

echo
cat "$CC_RESULTS"
grep -iE "lua.*(error|failed)|cleancuts\] error" "$TMP/vlc.log" | grep -v "Interrupted" | head -20
P=$(grep -c '^PASS' "$CC_RESULTS"); F=$(grep -c '^FAIL' "$CC_RESULTS")
echo; echo "$P passed, $F failed   (logs: $TMP)"
[ "$F" -eq 0 ] && [ "$P" -gt 0 ]
