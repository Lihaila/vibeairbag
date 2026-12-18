<p align="center"><img src="docs/icon-1024.png" width="112" alt="VibeAirbag icon"></p>

<h1 align="center">VibeAirbag</h1>

<p align="center"><b>A concurrency airbag for vibe coding.</b><br>
Run Claude Code, Qwen Code, Codex, Gemini CLI, Cursor and friends on the same repo without them overwriting each other.</p>

<p align="center">
<a href="https://github.com/Lihaila/vibeairbag/releases/latest/download/VibeAirbag.dmg"><b>Download for macOS</b></a> ·
<a href="https://lihaila.com/en/vibeairbag">lihaila.com/vibeairbag</a> ·
macOS 14+ · Apple silicon & Intel · signed & notarized · MIT
</p>

<p align="center"><img src="docs/demo.gif" width="440" alt="VibeAirbag demo: two agents queue for one file, a tug-of-war trips the airbag, one click rewinds"></p>

<p align="center"><img src="docs/window-overview.png" width="760" alt="VibeAirbag main window: Overview with a queued conflict, four agents and the live activity log"></p>

## Why

Running two or three coding agents at once is great until they hit the same file. One agent's edit lands on top of the other's, and both carry on. Or two agents disagree, revert each other's change over and over, and burn tokens all afternoon. VibeAirbag sits in your menu bar and makes the agents take turns.

- **File locks across tools.** Before an agent writes a file, it takes a lock. A second agent that wants the same file **waits in line** instead of overwriting it. Locks auto-release after 60 s, so a crashed agent can't deadlock anything.
- **Loop breaker.** VibeAirbag hashes the file's content each time an agent is granted a lock, and trips on **oscillation** (A→B→A→B), **tug-of-war** (two agents reverting each other, both named), **no progress** (6 attempts that change nothing) or a runaway rate (more than 40 edit requests per file per minute). Busy refactors that make real progress never trip it. Once it trips, every edit is blocked until you press **Reset Airbag**.
- **APFS snapshots + Rewind.** Every file is cloned with `clonefile(2)` (the call behind `cp -c`) before an agent touches it. That takes about 0 bytes and under a millisecond. One click restores any version, and the rewind itself is undoable.
- **Panic buttons.** Pause (`SIGSTOP`), Resume or Kill any agent together with its child processes.
- **Keep awake** while agents are running.
- **A real Mac app.** A sidebar window (Overview, Agents, File Locks, Activity, Rewind, Integrations) with native tables, search, context menus, Settings (⌘,) and Dark Mode. Close it and VibeAirbag keeps watching from the menu bar.
- **100% local.** No account, no telemetry, nothing leaves `127.0.0.1`.

## Supported agents

| Agent | Detected | Integration | Protection |
|---|---|---|---|
| Claude Code | ✓ | `PreToolUse`/`PostToolUse` hooks in `~/.claude/settings.json` | **enforced** (blocked edits get the reason) |
| Qwen Code | ✓ | hooks in `~/.qwen/settings.json` | **enforced** |
| Qoder (IDE + CLI) | ✓ | hooks in `~/.qoder/settings.json` | **enforced** |
| Devin CLI | ✓ | hooks in `~/.config/devin/config.json` | **enforced** |
| Antigravity (`agy`), Cursor, Windsurf, Gemini CLI, Codex CLI, OpenCode | ✓ | stdio MCP server (`acquire_file_lock` / `release_file_lock`) | advisory: the model has to call it, so add the Safety Prompt to its rules |

Each toggle in the **Setup** tab backs up the config first, merges only VibeAirbag's entries, and removes exactly those when you turn it off. A file that isn't plain JSON (for example JSON with comments) is left untouched.

## Install

1. Download [`VibeAirbag.dmg`](https://github.com/Lihaila/vibeairbag/releases/latest/download/VibeAirbag.dmg), open it and drag the app to Applications. The app is signed with a Developer ID and notarized by Apple.
2. Click the shield in the menu bar, open **Setup** and switch on your agents.

Or build it yourself:

```bash
git clone https://github.com/Lihaila/vibeairbag && cd vibeairbag
swift build && swift run          # dev run (menu bar only, no Dock icon)
./build_app.sh                    # → build/VibeAirbag.app (ad-hoc signed)
./test_airbag.sh                  # 65 end-to-end checks
```

Zero dependencies: Swift 6, SwiftUI `MenuBarExtra`, `Network`, `IOKit`, `UserNotifications`. Building needs Xcode 16 or newer.

## How it works

```
 Claude Code ─┐  hook: vibe-airbag-hook.sh pre/post
 Qwen Code  ──┤                                   ┌─ lock table + FIFO queue
 Qoder, Devin ┼──► 127.0.0.1:49152  VibeAirbag ───┼─ loop detector (content hashes)
 Cursor, agy ─┤  MCP: vibe-airbag-mcp.py           ├─ APFS snapshots → Rewind
 Codex, …    ─┘                                   └─ process sniffer · keep-awake · panic
```

### HTTP API (loopback only)

| Endpoint | Result |
|---|---|
| `GET /acquire?agent=A&file=/abs/path[&session=S&timeout=90]` | `200 GRANTED` (with `snapshot`, `waited_ms`) · `423 TRIPPED` · `408 TIMEOUT` |
| `GET /release?file=/abs/path[&agent=A&session=S]` | `200 RELEASED` / `NOT_LOCKED` · `409 NOT_OWNER` |
| `GET /reset` | `200 ARMED` |
| `GET /status` | locks, queue, snapshots, agents, `trip_kind`, `trip_reason` |

Browser requests (anything with an `Origin` header) are refused. VibeAirbag prefers port **49152**. On many Macs Apple's `rapportd` already holds that port, so the app moves to the next free one and writes the port it uses to `~/Library/Application Support/VibeAirbag/port`, where the hook and MCP scripts look it up. Locks belong to an agent **session**: a tool that runs two sets of hooks (Devin also loads Claude Code's) never blocks on its own lock.

### Use it from anything

```bash
# any script, CI job or homemade agent
H=~/Library/Application\ Support/VibeAirbag/bin/vibe-airbag-hook.sh
"$H" pre  --agent my-bot --file "$PWD/src/app.ts"   # waits while another agent holds it; exit 2 if tripped
"$H" post --agent my-bot --file "$PWD/src/app.ts"
```

## Command-line flags

```
--headless                 lock server only, no UI          --no-notify        no notifications
--port N / --preferred-port N                               --lock-ttl S       lock expiry (default 60)
--data-dir PATH            alternative data root
--integrate <claudeCode|qwenCode|qoder|devin|openCode|antigravity|cursor|windsurf|geminiCLI|codexCLI> on|off|status
--background               start in the menu bar without opening the window
--pane overview|agents|locks|activity|rewind|integrations    first pane shown
--demo                     demo agents and events (use with --data-dir and --preferred-port)
--render-ui DIR / --render-demo OUT.gif                     screenshots and the demo above
```

## Releasing

`./release.sh` builds a universal binary, signs it with the Developer ID, notarizes it, staples the ticket, and produces a signed, notarized DMG.

## License

MIT © 2026 [Lihai La LLC](https://lihaila.com). Agent logos come from [lobe-icons](https://github.com/lobehub/lobe-icons) (MIT) and are trademarks of their owners; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). VibeAirbag is not affiliated with Anthropic, Alibaba, OpenAI, Google, Anysphere, Cognition or any other agent vendor.
