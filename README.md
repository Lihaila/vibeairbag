<p align="center">
  <img src="docs/icon-1024.png" width="128" alt="VibeAirbag">
</p>

<h1 align="center">VibeAirbag</h1>

<p align="center">
  <b>Your AI coding agents, taking turns.</b><br>
  Run Claude Code, Qwen Code, Codex, Gemini CLI and Cursor on one repo<br>
  without them overwriting each other.
</p>

<p align="center">
  <a href="https://github.com/Lihaila/vibeairbag/releases/latest/download/VibeAirbag.dmg"><img src="https://img.shields.io/badge/Download-macOS-1f3b34?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/github/v/release/Lihaila/vibeairbag?label=version&color=2f5d50" alt="version">
  <img src="https://img.shields.io/badge/macOS-14%2B-2f5d50" alt="macOS 14+">
  <img src="https://img.shields.io/badge/notarized-Apple-2f5d50" alt="notarized">
  <img src="https://img.shields.io/badge/license-MIT-2f5d50" alt="MIT">
  <img src="https://img.shields.io/badge/English%20·%20中文%20·%20日本語%20·%20한국어-2f5d50" alt="English, Chinese, Japanese, Korean">
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/demo-dark.gif">
    <img src="docs/demo.gif" width="820" alt="Recorded from the app: Qwen Code waits while Claude Code holds a file, then Codex and Gemini revert each other until the airbag deploys">
  </picture>
  <br><sub>Recorded from the app itself, with demo agents.</sub>
</p>

---

Two agents on one repo work fine until they touch the same file. Then one agent's edit lands on top of the other's and both carry on. Or two agents disagree and keep reverting each other on your tokens. **VibeAirbag** makes agents take turns, notices when they start going in circles, and keeps a snapshot of every file they touch.

### What it does

**Agents take turns.** Before an agent writes a file, it takes a lock. A second agent that wants the same file waits in line instead of overwriting it. Locks release themselves after 60 seconds, so a crashed agent never blocks the rest.

**A loop breaker that reads the code.** It hashes each file every time an agent is granted a lock. When content keeps going back to earlier versions (A→B→A), or two agents revert each other, or edits stop changing anything, the airbag deploys and names who did it. A busy refactor that makes real progress never trips it.

**One-click rewind.** Every file is cloned with APFS copy-on-write before an agent touches it: instant, and no extra disk space until the file changes. Restore any version; the rewind itself can be undone.

**A panic button for each agent.** See every running agent with its project, git branch and uptime. Pause, resume or kill one together with its child processes. Your Mac stays awake while agents work.

**100% local.** Nothing leaves `127.0.0.1`: no account, no telemetry, zero dependencies.

<table>
  <tr>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/screens/en-dark-locks.png">
        <img src="docs/screens/en-light-locks.png" alt="File Locks: Claude Code holds CartService.swift, Qwen Code waits">
      </picture>
      <p align="center"><sub><b>File Locks</b>: who holds what, who's waiting</sub></p>
    </td>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/screens/en-dark-integrations.png">
        <img src="docs/screens/en-light-integrations.png" alt="Integrations: one switch per tool">
      </picture>
      <p align="center"><sub><b>Integrations</b>: one switch per tool</sub></p>
    </td>
  </tr>
</table>

### Works with the agents you use

| | Agents | How |
|---|---|---|
| **Enforced** | Claude Code · Qwen Code · Qoder (IDE + CLI) · Devin CLI | `PreToolUse` / `PostToolUse` hooks. A busy file or a deployed airbag blocks the edit and tells the agent why. |
| **Advisory** | Antigravity · Cursor · Windsurf · Gemini CLI · Codex CLI · OpenCode | A stdio MCP server with `acquire_file_lock` / `release_file_lock`. Works when the model calls it; add the Safety Prompt to the agent's rules. |

Each switch backs up the config first, merges only VibeAirbag's entries and removes exactly those when you turn it off. A config file that isn't plain JSON (for example JSON with comments) is left untouched.

### Speaks your language

English, 简体中文, 日本語 and 한국어. It follows macOS, or you can pick a language in Settings (the gear button in the toolbar, or ⌘,).

<table>
  <tr>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screens/zh-Hans-dark-overview.png"><img src="docs/screens/zh-Hans-light-overview.png" alt="简体中文"></picture></td>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screens/ja-dark-overview.png"><img src="docs/screens/ja-light-overview.png" alt="日本語"></picture></td>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screens/ko-dark-overview.png"><img src="docs/screens/ko-light-overview.png" alt="한국어"></picture></td>
  </tr>
</table>

### Install

1. [Download `VibeAirbag.dmg`](https://github.com/Lihaila/vibeairbag/releases/latest/download/VibeAirbag.dmg). The app is signed with a Developer ID and notarized by Apple. Drag it to Applications.
2. Open **Integrations** and switch on the tools you use.

Then code as usual. Close the window and VibeAirbag keeps watching from the menu bar.

<details>
<summary><b>Build from source</b></summary>

```bash
git clone https://github.com/Lihaila/vibeairbag && cd vibeairbag
swift build && swift run       # dev run
./build_app.sh                 # → build/VibeAirbag.app (ad-hoc signed)
./test_airbag.sh               # 65 end-to-end checks
./release.sh                   # universal build, Developer ID, notarized DMG
```

Swift 6 and SwiftUI, with no dependencies. Building needs Xcode 16 or newer. UI strings live in `tools/strings.py`, and `python3 tools/extract-strings.py --check` lists any missing translations. The screenshots and demo come from the real app: `tools/capture-shots.sh` and `tools/record-demo.sh`.
</details>

<details>
<summary><b>How it works</b></summary>

```
 Claude Code ─┐  hook: vibe-airbag-hook.sh pre/post
 Qwen Code  ──┤                                   ┌─ lock table + FIFO queue
 Qoder, Devin ┼──► 127.0.0.1:49152  VibeAirbag ───┼─ loop detector (content hashes)
 Cursor, agy ─┤  MCP: vibe-airbag-mcp.py           ├─ APFS snapshots → Rewind
 Codex, …    ─┘                                   └─ process sniffer · keep-awake · panic
```

| Endpoint | Result |
|---|---|
| `GET /acquire?agent=A&file=/abs/path[&session=S&timeout=90]` | `200 GRANTED` (with `snapshot`, `waited_ms`) · `423 TRIPPED` · `408 TIMEOUT` |
| `GET /release?file=/abs/path[&agent=A&session=S]` | `200 RELEASED` / `NOT_LOCKED` · `409 NOT_OWNER` |
| `GET /reset` | `200 ARMED` |
| `GET /status` | locks, queue, snapshots, agents, `trip_kind`, `trip_reason` |

- Loopback only. Requests with an `Origin` header (browsers) are refused.
- The app prefers port **49152**. Apple's `rapportd` often holds that port, so VibeAirbag moves to the next free one and writes the port it uses to `~/Library/Application Support/VibeAirbag/port`. The scripts read it from there.
- Locks belong to an agent **session**: a tool that runs two sets of hooks (Devin also loads Claude Code's) never blocks on itself.
- The loop breaker trips on 3 returns to an earlier version within 5 minutes, 6 grants with no change, or more than 40 requests per file per minute.

Use it from any script:

```bash
H=~/Library/Application\ Support/VibeAirbag/bin/vibe-airbag-hook.sh
"$H" pre  --agent my-bot --file "$PWD/src/app.ts"   # waits while another agent holds it; exit 2 if tripped
"$H" post --agent my-bot --file "$PWD/src/app.ts"
```

Command-line flags: `--background` (menu bar only), `--pane NAME`, `--headless` (lock server only), `--port N` / `--preferred-port N`, `--lock-ttl S`, `--data-dir PATH`, `--no-notify`, `--integrate <tool> on|off|status`, `--demo` / `--demo-animate`.
</details>

---

<p align="center">
  <sub>MIT © 2026 <a href="https://lihaila.com/en/vibeairbag">Lihai La LLC</a> · Agent logos from <a href="https://github.com/lobehub/lobe-icons">lobe-icons</a> (MIT), trademarks of their owners (see <a href="THIRD_PARTY_NOTICES.md">notices</a>) · Not affiliated with any agent vendor.</sub>
</p>
