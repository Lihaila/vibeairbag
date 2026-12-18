#!/bin/bash
# vibe-airbag-hook.sh: VibeAirbag file-lock hook for CLI coding agents.
#
#   vibe-airbag-hook.sh pre  [--agent NAME] [--file PATH]... [--port N] [--wait SECONDS]
#   vibe-airbag-hook.sh post [--agent NAME] [--file PATH]... [--port N]
#
# `pre` acquires a write lock on every target file (blocking while another agent holds it)
# and `post` releases them. With no --file, the hook's JSON payload is read from stdin,
# which is what Claude Code (PreToolUse / PostToolUse) and Codex-style hooks send:
#   tool_input.file_path | tool_input.path | tool_input.notebook_path, or the
#   "*** Update/Add/Delete File:" lines of an apply_patch call.
#
# Exit codes (Claude Code semantics): 0 = allow; 2 = block the tool call, and the reason on
# stderr is shown to the model. If VibeAirbag is not running the hook fails open (exit 0).
#
# Only needs /bin/bash 3.2, curl and plutil, all shipped with macOS.

set -u
PORT_FILE="$HOME/Library/Application Support/VibeAirbag/port"
if [ -n "${VIBEAIRBAG_PORT:-}" ]; then PORT="$VIBEAIRBAG_PORT"
elif [ -r "$PORT_FILE" ]; then PORT="$(tr -dc '0-9' < "$PORT_FILE")"
else PORT=49152; fi
[ -n "$PORT" ] || PORT=49152
AGENT="${VIBEAIRBAG_AGENT:-}"
WAIT="${VIBEAIRBAG_WAIT:-110}"
MODE="${1:-}"
[ $# -gt 0 ] && shift
FILES=""
NL='
'

while [ $# -gt 0 ]; do
  case "$1" in
    --agent) AGENT="${2:-}"; shift 2 ;;
    --file)  FILES="${FILES}${2:-}${NL}"; shift 2 ;;
    --port)  PORT="${2:-$PORT}"; shift 2 ;;
    --wait)  WAIT="${2:-$WAIT}"; shift 2 ;;
    *) shift ;;
  esac
done

case "$MODE" in
  pre|acquire) MODE=pre ;;
  post|release) MODE=post ;;
  *) echo "usage: $0 pre|post [--agent NAME] [--file PATH]..." >&2; exit 0 ;;
esac

PAYLOAD=""
if [ ! -t 0 ]; then PAYLOAD="$(cat)"; fi

# Opt-in troubleshooting: `touch ~/Library/Application\ Support/VibeAirbag/debug`.
DATA_DIR="$HOME/Library/Application Support/VibeAirbag"
if [ -e "$DATA_DIR/debug" ]; then
  { printf '%s %s agent=%s\n' "$(date '+%H:%M:%S')" "$MODE" "$AGENT"; printf '%s\n' "$PAYLOAD" | cut -c1-600; } >> "$DATA_DIR/hook.log" 2>/dev/null
fi

json_get() {  # json_get key.path  -> value or empty
  [ -n "$PAYLOAD" ] || return 0
  printf '%s' "$PAYLOAD" | /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null || true
}

SESSION="$(json_get session_id)"
CWD="$(json_get cwd)"
[ -n "$CWD" ] || CWD="$PWD"
[ -n "$AGENT" ] || AGENT="agent"
# Two sessions of the same tool must not share a lock identity.
if [ -n "$SESSION" ]; then AGENT="${AGENT}:$(printf '%s' "$SESSION" | cut -c1-8)"; fi

if [ -z "$FILES" ] && [ -n "$PAYLOAD" ]; then
  for key in tool_input.file_path tool_input.path tool_input.notebook_path tool_input.target_file; do
    v="$(json_get "$key")"
    [ -n "$v" ] && FILES="${FILES}${v}${NL}"
  done
  # apply_patch style payloads (Codex): file headers inside the patch text.
  patched="$(printf '%s' "$PAYLOAD" | grep -oE '\*\*\* (Update|Add|Delete) File: [^\\"]+|\*\*\* Move to: [^\\"]+' \
             | sed -E 's/^\*\*\* (Update|Add|Delete) File: //; s/^\*\*\* Move to: //')"
  [ -n "$patched" ] && FILES="${FILES}${patched}${NL}"
fi

[ -n "$FILES" ] || exit 0   # not a file-writing call

# Absolute, de-duplicated, sorted (a fixed order avoids lock-order deadlocks between agents).
absolutize() {  # bash 3.2 cannot parse `case` inside $(...), so this lives in a function
  local f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      (/*) printf '%s\n' "$f" ;;
      ("~"/*) printf '%s\n' "$HOME/${f#\~/}" ;;
      (*) printf '%s\n' "$CWD/$f" ;;
    esac
  done
}
TARGETS="$(printf '%s' "$FILES" | absolutize | sort -u)"

BASE="http://127.0.0.1:${PORT}"

call() {  # call endpoint file [extra curl args...]  -> sets CODE and BODY
  local endpoint="$1" file="$2"; shift 2
  local out
  out="$(curl -sS --noproxy '*' -o - -w $'\n%{http_code}' --get \
        --data-urlencode "file=${file}" --data-urlencode "agent=${AGENT}" \
        --data-urlencode "session=${SESSION}" "$@" \
        "${BASE}/${endpoint}" 2>/dev/null)"
  CODE="$(printf '%s' "$out" | tail -n 1)"
  BODY="$(printf '%s' "$out" | sed '$d')"
}

field() { printf '%s' "$BODY" | /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null || true; }

if [ "$MODE" = "post" ]; then
  printf '%s\n' "$TARGETS" | while IFS= read -r f; do
    [ -n "$f" ] && call release "$f" --max-time 5
  done
  exit 0
fi

ACQUIRED=""
while IFS= read -r f; do
  [ -n "$f" ] || continue
  call acquire "$f" --max-time "$((WAIT + 5))" --data-urlencode "timeout=${WAIT}"
  case "$CODE" in
    200)
      ACQUIRED="${ACQUIRED}${f}${NL}" ;;
    423|408)
      # Give back anything we already hold, then block the tool call.
      printf '%s' "$ACQUIRED" | while IFS= read -r g; do [ -n "$g" ] && call release "$g" --max-time 5; done
      msg="$(field message)"
      if [ "$CODE" = "423" ]; then
        echo "VibeAirbag: AIRBAG DEPLOYED. ${msg:-Edit loop detected.} Do not retry this edit." >&2
      else
        echo "VibeAirbag: ${f} is locked by another agent (${msg:-timed out}). Wait and retry later, or work on a different file." >&2
      fi
      exit 2 ;;
    000|"")
      exit 0 ;;   # server not running: fail open
    *)
      : ;;        # unexpected answer: do not block the user's work
  esac
done <<EOF
$TARGETS
EOF
exit 0
