#!/bin/bash
# Records the real app window running the scripted demo, as a GIF.
#   tools/record-demo.sh [out.gif] [light|dark] [lang]      (needs ./build_app.sh first)
# Runs an isolated instance (own port and data folder); never touches your real setup.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-docs/demo.gif}"; THEME="${2:-light}"; LANG_CODE="${3:-en}"
WORK="$(mktemp -d)"; FR="$WORK/frames"; mkdir -p "$FR"
BIN=build/VibeAirbag.app/Contents/MacOS/VibeAirbag
APPEARANCE=(-NSRequiresAquaSystemAppearance YES); [ "$THEME" = dark ] && APPEARANCE=(-AppleInterfaceStyle Dark)
rm -rf /tmp/vibeairbag-live-demo
"$BIN" --demo-animate --pane overview --preferred-port 49320 --data-dir "$WORK/data" --no-notify \
  -AppleLanguages "($LANG_CODE)" "${APPEARANCE[@]}" >/dev/null 2>&1 &
PID=$!
trap 'kill $PID 2>/dev/null; rm -rf "$WORK"' EXIT
cat > "$WORK/winid.swift" <<'SW'
import CoreGraphics
let pid = Int(CommandLine.arguments[1])!
let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
for w in list where (w[kCGWindowOwnerPID as String] as? Int) == pid && (w[kCGWindowLayer as String] as? Int) == 0 { print(w[kCGWindowNumber as String]!) }
SW
WID=""; for _ in $(seq 1 40); do WID=$(swift "$WORK/winid.swift" $PID | head -1); [ -n "$WID" ] && break; sleep 0.25; done
[ -n "$WID" ] || { echo "window not found"; exit 1; }
START=$(python3 -c 'import time; print(time.time())')
n=0
while kill -0 $PID 2>/dev/null; do
  NOW=$(python3 -c 'import time; print(time.time())')
  ELAPSED=$(python3 -c "print($NOW-$START)")
  python3 -c "import sys; sys.exit(0 if $ELAPSED < ${DURATION:-38} else 1)" || break
  screencapture -x -o -l "$WID" "$FR/$(printf %04d $n).png"
  echo "$ELAPSED" >> "$FR/times.txt"
  n=$((n+1)); sleep 0.3
done
W="${WIDTH:-1080}"
if command -v ffmpeg >/dev/null; then
  # Real capture times -> per-frame durations, one shared palette, no dithering: flat UI
  # colours stay exact (ImageIO's per-frame quantising washes out light greys).
  python3 - "$FR" <<'PY'
import os, sys
fr = sys.argv[1]
t = [float(x) for x in open(os.path.join(fr, "times.txt")).read().split()]
files = sorted(f for f in os.listdir(fr) if f.endswith(".png"))
with open(os.path.join(fr, "list.txt"), "w") as out:
    out.write("ffconcat version 1.0\n")
    for i, f in enumerate(files):
        d = (t[i + 1] - t[i]) if i + 1 < len(t) else 2.0
        out.write(f"file '{f}'\nduration {d:.3f}\n")
    out.write(f"file '{files[-1]}'\n")
PY
  ffmpeg -loglevel error -y -f concat -safe 0 -i "$FR/list.txt" \
    -vf "scale=$W:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=256:stats_mode=full[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" -fps_mode vfr \
    -loop 0 "$OUT"
  ffmpeg -loglevel error -y -f concat -safe 0 -i "$FR/list.txt" \
    -vf "fps=30,scale=$((W*2)):-2:flags=lanczos,format=yuv420p" -c:v libx264 -crf 18 -preset slow -movflags +faststart \
    "${OUT%.gif}.mp4"
  ls -la "$OUT" "${OUT%.gif}.mp4"
else
  swift tools/frames-to-gif.swift "$FR" "$OUT" "$W"
  ls -la "$OUT"
fi
