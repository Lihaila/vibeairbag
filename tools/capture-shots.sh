#!/bin/bash
# Captures the real app window, in demo mode, for every language, theme and pane given.
#   tools/capture-shots.sh OUT_DIR "en zh-Hans ja ko" "light dark" "overview locks integrations"
# Files: OUT_DIR/<lang>-<theme>-<pane>.png (Retina). Needs ./build_app.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$1"; LANGS="${2:-en}"; THEMES="${3:-light}"; PANES="${4:-overview}"
mkdir -p "$OUT"
BIN=build/VibeAirbag.app/Contents/MacOS/VibeAirbag
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/winid.swift" <<'SW'
import CoreGraphics
let pid = Int(CommandLine.arguments[1])!
let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
for w in list where (w[kCGWindowOwnerPID as String] as? Int) == pid && (w[kCGWindowLayer as String] as? Int) == 0 { print(w[kCGWindowNumber as String]!) }
SW
swiftc -O -o "$WORK/winid" "$WORK/winid.swift" 2>/dev/null
for lang in $LANGS; do for theme in $THEMES; do for pane in $PANES; do
  APPEARANCE=(-NSRequiresAquaSystemAppearance YES); [ "$theme" = dark ] && APPEARANCE=(-AppleInterfaceStyle Dark)
  rm -rf "$WORK/data" /tmp/vibeairbag-live-demo
  "$BIN" --demo --pane "$pane" --preferred-port 49340 --data-dir "$WORK/data" --no-notify \
    -AppleLanguages "($lang)" "${APPEARANCE[@]}" >/dev/null 2>&1 &
  PID=$!
  sleep 4.5
  WID=$("$WORK/winid" $PID | head -1)
  screencapture -x -o -l "$WID" "$OUT/$lang-$theme-$pane.png"
  kill $PID; wait $PID 2>/dev/null || true
  echo "$lang $theme $pane"
done; done; done
