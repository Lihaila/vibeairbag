#!/bin/bash
# End-to-end verification for VibeAirbag.
#
# Builds the release binary, starts it headless on a private port with a throw-away data dir,
# then checks: lock queuing between two agents, APFS snapshot creation, the 60 s lock-expiry
# failsafe (shortened TTL), the content-aware loop breaker, reset, the Claude Code hook
# script and the MCP stdio server.
#
#   ./test_airbag.sh                 (env TEST_PORT=... to change the port, default 49199)
set -uo pipefail
cd "$(dirname "$0")"

PORT="${TEST_PORT:-49199}"
TTL_PORT=$((PORT + 1))
BASE="http://127.0.0.1:${PORT}"
WORK="$(mktemp -d "${TMPDIR%/}/vibeairbag-test.XXXXXX" 2>/dev/null || mktemp -d /tmp/vibeairbag-test.XXXXXX)"
DATA="$WORK/data"
PROJECT="$WORK/project"
mkdir -p "$PROJECT"
PIDS=()
PASS=0
FAIL=0

green() { printf '\033[32m%s\033[0m\n' "$*"; }
red()   { printf '\033[31m%s\033[0m\n' "$*"; }
bold()  { printf '\n\033[1m%s\033[0m\n' "$*"; }
ok()    { PASS=$((PASS + 1)); green "  PASS  $*"; }
bad()   { FAIL=$((FAIL + 1)); red   "  FAIL  $*"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

cleanup() {
  for p in ${PIDS[@]+"${PIDS[@]}"}; do kill "$p" 2>/dev/null; done
  wait 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT

# GET helper: http_get <base> <endpoint> key=value...  -> prints body, sets CODE
http() {
  local base="$1" endpoint="$2"; shift 2
  local args=()
  for kv in "$@"; do args+=(--data-urlencode "$kv"); done
  local out
  out="$(curl -sS --noproxy '*' --max-time 30 -o - -w $'\n%{http_code}' --get ${args[@]+"${args[@]}"} "$base/$endpoint")"
  CODE="$(printf '%s' "$out" | tail -n 1)"
  BODY="$(printf '%s' "$out" | sed '$d')"
}
jget() { printf '%s' "$BODY" | plutil -extract "$1" raw -o - - 2>/dev/null; }

start_server() {  # start_server <port> <extra args...>
  local port="$1"; shift
  "$BIN" --headless --no-notify --port "$port" --data-dir "$DATA-$port" "$@" 2>"$WORK/server-$port.log" &
  PIDS+=($!)
  for _ in $(seq 1 50); do
    curl -s --noproxy '*' "http://127.0.0.1:$port/health" >/dev/null 2>&1 && return 0
    sleep 0.1
  done
  red "server on port $port did not start"; cat "$WORK/server-$port.log"; exit 1
}

bold "Build"
swift build -c release 2>&1 | tail -n 1
BIN="$(swift build -c release --show-bin-path)/VibeAirbag"
[ -x "$BIN" ] || { red "binary not found: $BIN"; exit 1; }

if curl -s --noproxy '*' --max-time 1 "$BASE/health" >/dev/null 2>&1; then
  red "port $PORT is already in use; set TEST_PORT"; exit 1
fi
start_server "$PORT"
green "  server up on $BASE (data: $DATA-$PORT)"
SNAPDIR="$DATA-$PORT/Snapshots"

# ---------------------------------------------------------------------------------------------
bold "1. Two agents race for the same file"
TARGET="$PROJECT/App.swift"
printf 'let version = 1\n' > "$TARGET"

http "$BASE" acquire agent=claude-code "file=$TARGET"
check "claude-code acquires App.swift immediately (HTTP 200)" '[ "$CODE" = 200 ] && [ "$(jget status)" = GRANTED ]'
SNAP1="$(jget snapshot)"
check "APFS snapshot created before claude-code's write" '[ -f "$SNAP1" ] && grep -q "version = 1" "$SNAP1"'
check "snapshot is a copy-on-write clone (clonefile)" '[ "$(jget snapshot_clone)" = true ]'
check "snapshot lives in the Snapshots directory" '[ "$(cd "$(dirname "$SNAP1")" && pwd -P)" = "$(cd "$SNAPDIR" && pwd -P)" ]'

# agy-cli now asks for the same file in the background: it must block.
T0=$(date +%s)
( http "$BASE" acquire agent=agy-cli "file=$TARGET"; printf '%s\n%s\n' "$CODE" "$BODY" > "$WORK/agy.out" ) &
AGY=$!
sleep 1.5
check "agy-cli is still blocked while claude-code holds the lock" 'kill -0 $AGY 2>/dev/null && [ ! -s "$WORK/agy.out" ]'

http "$BASE" status
check "status reports QUEUING with 1 waiter" '[ "$(jget status)" = QUEUING ] && [ "$(jget queue.0.agent)" = agy-cli ]'
check "conflictsBlocked counter is 1" '[ "$(jget conflicts_blocked)" = 1 ]'

http "$BASE" acquire agent=agy-cli "file=$PROJECT/Other.swift"
check "locks are per file: agy-cli can lock a different file meanwhile" '[ "$CODE" = 200 ]'
http "$BASE" release agent=agy-cli "file=$PROJECT/Other.swift"

http "$BASE" release agent=agy-cli "file=$TARGET"
check "agy-cli cannot release claude-code's lock (409 NOT_OWNER)" '[ "$CODE" = 409 ]'

# claude-code writes, then releases: agy-cli is woken and gets the lock.
printf 'let version = 2  // claude-code\n' > "$TARGET"
http "$BASE" release agent=claude-code "file=$TARGET"
check "claude-code releases (RELEASED)" '[ "$(jget status)" = RELEASED ]'
wait $AGY
AGY_CODE="$(sed -n 1p "$WORK/agy.out")"
BODY="$(sed '1d' "$WORK/agy.out")"
check "agy-cli is granted right after the release" '[ "$AGY_CODE" = 200 ] && [ "$(jget status)" = GRANTED ]'
check "agy-cli waited ~1.5 s in the queue (waited_ms >= 1000)" '[ "$(jget waited_ms)" -ge 1000 ]'
SNAP2="$(jget snapshot)"
check "second snapshot captured claude-code's version before agy-cli writes" '[ -f "$SNAP2" ] && grep -q "claude-code" "$SNAP2"'
http "$BASE" release agent=agy-cli "file=$TARGET"

NEWFILE="$PROJECT/sub/Brand New.swift"
http "$BASE" acquire agent=claude-code "file=$NEWFILE"
mkdir -p "$PROJECT/sub" && printf 'new\n' > "$NEWFILE"
http "$BASE" release agent=claude-code "file=$NEWFILE"
check "a file created while locked is released under the same key (RELEASED)" '[ "$(jget status)" = RELEASED ]'
http "$BASE" acquire agent=claude-code "file=/tmp/../tmp/vibeairbag-alias-$$"
LOCKED_AS="$(jget file)"
http "$BASE" release agent=claude-code "file=/private/tmp/vibeairbag-alias-$$"
check "/tmp and /private/tmp map to one lock" '[ "$(jget status)" = RELEASED ] && [ "$LOCKED_AS" = "/private/tmp/vibeairbag-alias-$$" ]'

# ---------------------------------------------------------------------------------------------
bold "2. Lock-expiry failsafe (TTL shortened to 2 s on a second instance)"
start_server "$TTL_PORT" --lock-ttl 2
TTL_BASE="http://127.0.0.1:$TTL_PORT"
http "$TTL_BASE" acquire agent=crashed-agent "file=$PROJECT/Stuck.swift"
START=$(date +%s)
http "$TTL_BASE" acquire agent=codex "file=$PROJECT/Stuck.swift"
ELAPSED=$(( $(date +%s) - START ))
check "a lock that is never released expires and is handed to the next agent" '[ "$CODE" = 200 ] && [ $ELAPSED -ge 1 ] && [ $ELAPSED -le 5 ]'

# ---------------------------------------------------------------------------------------------
bold "3. Loop breaker: content-aware (oscillation, tug-of-war, no progress, runaway rate)"
# edit_as <agent> <file> <new content|-> : acquire, write (unless -), release. Appends HTTP code to CODES.
edit_as() {
  http "$BASE" acquire "agent=$1" "file=$2"
  CODES="$CODES $CODE"
  if [ "$CODE" = 200 ]; then
    [ "$3" = "-" ] || printf '%s\n' "$3" > "$2"
    http "$BASE" release "agent=$1" "file=$2"
  fi
}
nth() { echo $CODES | cut -d" " -f"$1"; }

BUSY="$PROJECT/Busy.swift"; printf 'v0\n' > "$BUSY"; CODES=""
for i in $(seq 1 20); do edit_as claude-code "$BUSY" "v$i"; done
echo "  20 rapid edits that make progress:$CODES"
check "a busy refactor (20 edits in a few seconds, each one new) never trips" '[ "$(echo $CODES | tr " " "\n" | sort -u)" = 200 ]'
http "$BASE" status
check "airbag still armed" '[ "$(jget tripped)" = false ]'

LOOP="$PROJECT/Loop.swift"; printf 'A\n' > "$LOOP"; CODES=""
for c in B A B A B A; do edit_as claude-code "$LOOP" "$c"; done
echo "  one agent flipping A/B:$CODES"
check "oscillation A>B>A>B: edits 1-4 allowed" '[ "$(echo $CODES | cut -d" " -f1-4)" = "200 200 200 200" ]'
check "the 5th edit (3rd return to an old version) trips: 423" '[ "$(nth 5)" = 423 ] && [ "$(nth 6)" = 423 ]'
http "$BASE" status
check "status: Airbag Deployed, kind=oscillation, names the file" '[ "$(jget tripped)" = true ] && [ "$(jget trip_kind)" = oscillation ] && jget trip_reason | grep -q Loop.swift'
check "the tripping agent does not keep the lock" '[ -z "$(jget locks.0.file)" ]'
http "$BASE" acquire agent=agy-cli "file=$PROJECT/Unrelated.swift"
check "while deployed, every agent and every file is rejected" '[ "$CODE" = 423 ] && [ "$(jget status)" = TRIPPED ]'
http "$BASE" reset
check "Reset Airbag (GET /reset) re-arms" '[ "$(jget status)" = ARMED ]'
http "$BASE" acquire agent=agy-cli "file=$PROJECT/Unrelated.swift"
check "acquires work again after reset" '[ "$CODE" = 200 ]'
http "$BASE" release agent=agy-cli "file=$PROJECT/Unrelated.swift"

WAR="$PROJECT/Theme.swift"; printf 'base\n' > "$WAR"; CODES=""
for i in 1 2 3 4 5 6 7; do
  if [ $((i % 2)) = 1 ]; then edit_as claude-code "$WAR" "dark"; else edit_as agy-cli "$WAR" "light"; fi
done
echo "  two agents reverting each other:$CODES"
check "tug-of-war is caught on the 6th edit" '[ "$(echo $CODES | cut -d" " -f1-5)" = "200 200 200 200 200" ] && [ "$(nth 6)" = 423 ]'
http "$BASE" status
check "trip names both agents (kind=tugOfWar)" '[ "$(jget trip_kind)" = tugOfWar ] && jget trip_reason | grep -q agy-cli && jget trip_reason | grep -q claude-code'
http "$BASE" reset

STUCK="$PROJECT/Stuck2.swift"; printf 'same\n' > "$STUCK"; CODES=""
for i in 1 2 3 4 5 6; do edit_as codex "$STUCK" -; done
echo "  edits that change nothing:$CODES"
check "no progress: the 6th attempt on unchanged content trips" '[ "$(echo $CODES | cut -d" " -f1-5)" = "200 200 200 200 200" ] && [ "$(nth 6)" = 423 ]'
http "$BASE" status
check "kind=stall" '[ "$(jget trip_kind)" = stall ]'
http "$BASE" reset

FAST="$PROJECT/Fast.swift"; printf '0\n' > "$FAST"; CODES=""
for i in $(seq 1 41); do edit_as runaway "$FAST" "$i"; done
check "runaway safety net: 40 requests/min allowed, the 41st trips" '[ "$(nth 40)" = 200 ] && [ "$(nth 41)" = 423 ]'
http "$BASE" status
check "kind=rate" '[ "$(jget trip_kind)" = rate ]'
http "$BASE" reset

# ---------------------------------------------------------------------------------------------
bold "4. Claude Code hook script (PreToolUse / PostToolUse)"
HOOK="Scripts/vibe-airbag-hook.sh"
HOOKED="$PROJECT/Hooked.swift"
printf 'hook\n' > "$HOOKED"
PAYLOAD_A='{"session_id":"aaaa1111-session","cwd":"'"$PROJECT"'","tool_name":"Edit","tool_input":{"file_path":"Hooked.swift"}}'
PAYLOAD_B='{"session_id":"bbbb2222-session","cwd":"'"$PROJECT"'","tool_name":"Write","tool_input":{"file_path":"'"$HOOKED"'"}}'

printf '%s' "$PAYLOAD_A" | "$HOOK" pre --agent claude-code --port "$PORT"; RC=$?
check "pre hook (relative path) acquires and exits 0" '[ $RC -eq 0 ]'
http "$BASE" status
check "lock owner is claude-code:<session>" '[ "$(jget locks.0.agent)" = "claude-code:aaaa1111" ]'

printf '%s' "$PAYLOAD_B" | VIBEAIRBAG_WAIT=1 "$HOOK" pre --agent claude-code --port "$PORT" 2>"$WORK/hook.err"
RC=$?
check "a second Claude session is blocked: exit 2 after its wait times out" '[ $RC -eq 2 ] && grep -q "locked by another agent" "$WORK/hook.err"'

# Devin also runs Claude Code's hooks: one session, two hook names, must not block itself.
printf '%s' "$PAYLOAD_A" | VIBEAIRBAG_WAIT=2 "$HOOK" pre --agent devin --port "$PORT"; RC=$?
check "same session under another tool name shares the lock (no self-deadlock)" '[ $RC -eq 0 ]'
printf '%s' "$PAYLOAD_A" | "$HOOK" post --agent claude-code --port "$PORT"
http "$BASE" status
check "post hook releases the lock" '[ -z "$(jget locks.0.agent)" ]'

printf '%s' '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | "$HOOK" pre --agent claude-code --port "$PORT"; RC=$?
check "non-file tool calls pass straight through" '[ $RC -eq 0 ]'
printf '%s' "$PAYLOAD_A" | "$HOOK" pre --agent claude-code --port 1; RC=$?
check "hook fails open when VibeAirbag is not running" '[ $RC -eq 0 ]'

# ---------------------------------------------------------------------------------------------
bold "4b. Process sniffer recognises OpenCode, Devin and Qoder"
mkdir -p "$WORK/bin"
# Stand-in binaries (macOS kills relocated copies of system binaries like /bin/sleep).
printf '#include <unistd.h>\nint main(void){sleep(30);return 0;}\n' > "$WORK/bin/stub.c"
cc -o "$WORK/bin/stub" "$WORK/bin/stub.c"
for name in opencode devin qodercli; do cp "$WORK/bin/stub" "$WORK/bin/$name"; "$WORK/bin/$name" & PIDS+=($!); done
sleep 3
http "$BASE" status
has_kinds() { for k in "$@"; do printf '%s' "$BODY" | grep -q "\"kind\":\"$k\"" || return 1; done; }
check "OpenCode, Devin and Qoder processes are listed as agents" 'has_kinds OpenCode Devin Qoder'

# ---------------------------------------------------------------------------------------------
bold "5. MCP stdio server (agy / Cursor / Windsurf bridge)"
MCP_OUT="$( {
  printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"0"}}}'
  printf '%s\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
  printf '%s\n' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
  printf '%s\n' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"acquire_file_lock","arguments":{"file_path":"'"$PROJECT/Mcp.swift"'"}}}'
  sleep 1
  printf '%s\n' '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"release_file_lock","arguments":{"file_path":"'"$PROJECT/Mcp.swift"'"}}}'
  sleep 1
} | VIBEAIRBAG_PORT="$PORT" VIBEAIRBAG_AGENT=agy python3 Scripts/vibe-airbag-mcp.py )"
check "initialize answers with serverInfo vibe-airbag" 'echo "$MCP_OUT" | grep -q "\"id\":1.*vibe-airbag"'
check "tools/list exposes acquire_file_lock and release_file_lock" 'echo "$MCP_OUT" | grep "\"id\":2" | grep -q acquire_file_lock && echo "$MCP_OUT" | grep "\"id\":2" | grep -q release_file_lock'
check "acquire_file_lock returns GRANTED" 'echo "$MCP_OUT" | grep "\"id\":3" | grep -q "GRANTED"'
check "release_file_lock returns RELEASED" 'echo "$MCP_OUT" | grep "\"id\":4" | grep -q "RELEASED"'

# ---------------------------------------------------------------------------------------------
bold "6. Hardening"
CODE="$(curl -s --noproxy '*' -o /dev/null -w '%{http_code}' -H 'Origin: https://evil.example' "$BASE/reset")"
check "browser (Origin) requests are refused with 403" '[ "$CODE" = 403 ]'
http "$BASE" acquire agent=x file=relative/path.swift
check "relative paths are rejected (400)" '[ "$CODE" = 400 ]'

# ---------------------------------------------------------------------------------------------
bold "7. Port fallback + discovery (49152 is often held by macOS's rapportd)"
FAKEHOME="$WORK/home"
FALLBACK_DATA="$FAKEHOME/Library/Application Support/VibeAirbag"
mkdir -p "$FALLBACK_DATA"
# Ports $PORT and $TTL_PORT are taken by the two instances above, so this one must move on.
"$BIN" --headless --no-notify --preferred-port "$PORT" --data-dir "$FALLBACK_DATA" 2>"$WORK/server-fallback.log" &
PIDS+=($!)
for _ in $(seq 1 50); do [ -s "$FALLBACK_DATA/port" ] && break; sleep 0.1; done
FB_PORT="$(cat "$FALLBACK_DATA/port" 2>/dev/null | tr -dc 0-9)"
check "busy preferred ports are skipped; the bound port is published ($FB_PORT)" '[ "$FB_PORT" = "$((PORT + 2))" ]'
printf '%s' '{"session_id":"cccc3333","cwd":"'"$PROJECT"'","tool_input":{"file_path":"Found.swift"}}' \
  | HOME="$FAKEHOME" "$HOOK" pre --agent claude-code; RC=$?
http "http://127.0.0.1:$FB_PORT" status
check "hook finds the server through the port file (no --port given)" '[ $RC -eq 0 ] && [ "$(jget locks.0.agent)" = "claude-code:cccc3333" ]'
MCP_OUT="$(printf '%s\n' '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"airbag_status","arguments":{}}}' \
  | HOME="$FAKEHOME" python3 Scripts/vibe-airbag-mcp.py)"
check "MCP server finds it the same way" 'echo "$MCP_OUT" | grep -q Found.swift'

# ---------------------------------------------------------------------------------------------
bold "8. Setup integrations merge safely (fake home, your real configs are untouched)"
IH="$WORK/ihome"
IDATA="$WORK/idata"
mkdir -p "$IH/.claude" "$IH/.cursor" "$IH/.gemini/antigravity"
cat > "$IH/.claude/settings.json" <<'JSON'
{"model": "opus", "hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "my-own-hook.sh"}]}]}}
JSON
printf '{"mcpServers": {"github": {"command": "gh-mcp"}}}' > "$IH/.cursor/mcp.json"
integ() { VIBEAIRBAG_HOME="$IH" "$BIN" --integrate "$@" --data-dir "$IDATA" >/dev/null 2>&1; }

integ claudeCode on
J="$IH/.claude/settings.json"
check "Claude Code: VibeAirbag Pre/PostToolUse hooks added" 'grep -q "vibe-airbag-hook.sh. pre" "$J" && grep -q "vibe-airbag-hook.sh. post" "$J"'
check "Claude Code: failed edits release too (PostToolUseFailure)" 'grep -A8 PostToolUseFailure "$J" | grep -q vibe-airbag-hook'
check "Claude Code: the user's own hook and settings are kept" 'grep -q my-own-hook.sh "$J" && grep -q "\"opus\"" "$J"'
check "Claude Code: original backed up before writing" 'ls "$IDATA/Backups" | grep -q "claudeCode-.*settings.json"'
integ claudeCode off
check "Claude Code: off removes only VibeAirbag's entries" '! grep -q vibe-airbag "$J" && grep -q my-own-hook.sh "$J" && ! grep -q PostToolUse "$J"'

mkdir -p "$IH/.qwen"
printf '{"model": {"name": "qwen3-coder"}, "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "mine.sh"}]}]}}' > "$IH/.qwen/settings.json"
integ qwenCode on
Q="$IH/.qwen/settings.json"
check "Qwen Code: hooks added for edit|write_file|notebook_edit as agent qwen-code" 'grep -q "edit|write_file|notebook_edit" "$Q" && grep -q "pre --agent qwen-code" "$Q" && grep -q mine.sh "$Q"'
integ qwenCode off
check "Qwen Code: off restores the user's hooks only" '! grep -q vibe-airbag "$Q" && grep -q mine.sh "$Q" && grep -q qwen3-coder "$Q"'

mkdir -p "$IH/.qoder" "$IH/.config/devin" "$IH/.config/opencode"
printf '{"theme": "dark"}' > "$IH/.qoder/settings.json"
integ qoder on
check "Qoder: Claude-style hooks with its Edit/Write matcher, user keys kept" 'grep -q "pre --agent qoder" "$IH/.qoder/settings.json" && grep -q "Edit|Write" "$IH/.qoder/settings.json" && grep -q dark "$IH/.qoder/settings.json"'
printf '{"mcpServers": {"x": {"command": "y"}}}' > "$IH/.config/devin/config.json"
integ devin on
check "Devin: hooks for edit|write|apply_patch in ~/.config/devin/config.json" 'grep -q "pre --agent devin" "$IH/.config/devin/config.json" && grep -q apply_patch "$IH/.config/devin/config.json" && grep -q "\"x\"" "$IH/.config/devin/config.json"'
integ devin off
check "Devin: off removes them again" '! grep -q vibe-airbag "$IH/.config/devin/config.json"'
OC="$IH/.config/opencode/opencode.json"
printf '{"$schema": "https://opencode.ai/config.json"}' > "$OC"
integ openCode on
check "OpenCode (new file): registered under mcp.servers (V2), command array, environment" '[ "$(plutil -extract mcp.servers.vibe-airbag.type raw -o - "$OC")" = local ] && plutil -extract mcp.servers.vibe-airbag.command.1 raw -o - "$OC" | grep -q vibe-airbag-mcp.py'
integ openCode off
check "OpenCode: off leaves no empty mcp block" '! grep -q mcp "$OC" && grep -q schema "$OC"'
printf '{"mcp": {"github": {"type": "local", "command": ["gh-mcp"], "enabled": true}}}' > "$OC"
integ openCode on
check "OpenCode (existing V1 file): follows V1 layout mcp.<name> + enabled" '[ "$(plutil -extract mcp.vibe-airbag.enabled raw -o - "$OC")" = true ] && grep -q gh-mcp "$OC" && ! grep -q servers "$OC"'

integ cursor on
check "Cursor: vibe-airbag MCP server registered next to existing ones" 'grep -q "\"vibe-airbag\"" "$IH/.cursor/mcp.json" && grep -q gh-mcp "$IH/.cursor/mcp.json"'
integ cursor off
check "Cursor: off removes it again" '! grep -q vibe-airbag "$IH/.cursor/mcp.json" && grep -q gh-mcp "$IH/.cursor/mcp.json"'

integ antigravity on
check "Antigravity: mcp_config.json created with agent name agy" 'grep -q "\"agy\"" "$IH/.gemini/antigravity/mcp_config.json"'

printf '{ // comment\n "mcpServers": {} }' > "$IH/.cursor/mcp.json"
integ cursor on; RC=$?
check "a config that is not plain JSON is refused and left untouched" '[ $RC -ne 0 ] && grep -q "// comment" "$IH/.cursor/mcp.json"'

bold "Result: $PASS passed, $FAIL failed"
[ $FAIL -eq 0 ] && green "VibeAirbag end-to-end verification OK" || { red "Server log:"; tail -n 40 "$WORK/server-$PORT.log"; }
exit $FAIL
