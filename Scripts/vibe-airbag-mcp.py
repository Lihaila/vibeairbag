#!/usr/bin/env python3
"""VibeAirbag MCP server (stdio, Python 3 stdlib only).

Bridges MCP tool calls from Antigravity (agy), Cursor, Windsurf, Gemini CLI, Codex and other
MCP clients to the VibeAirbag menu bar app's lock server on 127.0.0.1:49152.

Tools:
  acquire_file_lock(file_path, agent_name?)  - blocks until the lock is granted
  release_file_lock(file_path, agent_name?)
  airbag_status()

Environment:
  VIBEAIRBAG_AGENT  agent name shown in VibeAirbag (default "mcp-agent")
  VIBEAIRBAG_PORT   lock server port (default: the port the app published, else 49152)
  VIBEAIRBAG_WAIT   max seconds to wait for a busy lock (default 50, below most client timeouts)
"""

import json
import os
import sys
import threading
import urllib.error
import urllib.parse
import urllib.request

PORT_FILE = os.path.expanduser("~/Library/Application Support/VibeAirbag/port")


def lock_server_port():
    """VIBEAIRBAG_PORT, else the port the app published (it moves off 49152 if that is taken)."""
    if os.environ.get("VIBEAIRBAG_PORT"):
        return int(os.environ["VIBEAIRBAG_PORT"])
    try:
        with open(PORT_FILE) as f:
            return int(f.read().strip())
    except (OSError, ValueError):
        return 49152

AGENT = os.environ.get("VIBEAIRBAG_AGENT", "mcp-agent")
WAIT = int(os.environ.get("VIBEAIRBAG_WAIT", "50"))
# One identity per client process, so two Cursor windows still exclude each other.
DEFAULT_AGENT = f"{AGENT}:{os.getppid()}"
SUPPORTED_PROTOCOLS = ["2025-06-18", "2025-03-26", "2024-11-05"]

_write_lock = threading.Lock()
_workers = []

TOOLS = [
    {
        "name": "acquire_file_lock",
        "description": (
            "Acquire an exclusive write lock on a file before creating, editing or deleting it. "
            "Blocks while another AI agent is editing the same file. Call this before EVERY file "
            "write and call release_file_lock right after. If the result is TRIPPED, stop editing "
            "and ask the user to review: an edit loop was detected."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "file_path": {"type": "string", "description": "Absolute path of the file to edit."},
                "agent_name": {"type": "string", "description": "Optional name identifying you."},
            },
            "required": ["file_path"],
        },
    },
    {
        "name": "release_file_lock",
        "description": "Release the write lock on a file once you have finished writing it.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "file_path": {"type": "string", "description": "Absolute path of the file."},
                "agent_name": {"type": "string", "description": "Same name used to acquire."},
            },
            "required": ["file_path"],
        },
    },
    {
        "name": "airbag_status",
        "description": "Show current VibeAirbag locks, queued agents and whether the airbag is deployed.",
        "inputSchema": {"type": "object", "properties": {}},
    },
]


def http_get(endpoint, params, timeout):
    query = urllib.parse.urlencode(params, quote_via=urllib.parse.quote)
    url = f"http://127.0.0.1:{lock_server_port()}/{endpoint}" + (f"?{query}" if query else "")
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(url, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read() or b"{}")
    except urllib.error.HTTPError as err:
        try:
            return err.code, json.loads(err.read() or b"{}")
        except ValueError:
            return err.code, {}
    except (urllib.error.URLError, OSError, ValueError) as err:
        return 0, {"status": "OFFLINE", "message": str(err)}


def abs_path(path):
    return os.path.abspath(os.path.expanduser(path))


def call_tool(name, args):
    """Returns (text, is_error)."""
    agent = (args.get("agent_name") or DEFAULT_AGENT).strip()
    if name == "airbag_status":
        code, body = http_get("status", {}, 5)
        if code == 0:
            return "VibeAirbag is not running; no locking is active.", False
        return json.dumps(body, indent=2), False

    path = args.get("file_path")
    if not path:
        return "file_path is required", True
    path = abs_path(path)

    if name == "acquire_file_lock":
        code, body = http_get("acquire", {"agent": agent, "file": path, "timeout": WAIT}, WAIT + 10)
        status = body.get("status", "")
        if code == 200:
            waited = body.get("waited_ms", 0)
            note = f" after waiting {waited / 1000:.1f}s for another agent" if waited else ""
            return f"GRANTED: you hold the write lock on {path}{note}. Release it when done.", False
        if code == 423:
            return f"TRIPPED: {body.get('message', 'Airbag deployed')}", True
        if code == 408:
            return (f"BUSY: {path} is still being edited by {body.get('holder', 'another agent')}. "
                    "Work on something else and retry later."), True
        if code == 0:
            return "VibeAirbag is not running; proceed without a lock.", False
        return f"{status or 'ERROR'}: {body.get('message', 'unexpected response')}", True

    if name == "release_file_lock":
        # Models often omit agent_name on release; only enforce ownership when they give one.
        params = {"file": path}
        if args.get("agent_name"):
            params["agent"] = agent
        code, body = http_get("release", params, 10)
        if code == 0:
            return "VibeAirbag is not running.", False
        if code == 409:
            return f"NOT_OWNER: the lock is held by {body.get('holder')}.", True
        return f"{body.get('status', 'RELEASED')}: {path}", False

    return f"Unknown tool: {name}", True


def send(message):
    with _write_lock:
        sys.stdout.write(json.dumps(message, separators=(",", ":")) + "\n")
        sys.stdout.flush()


def handle_call(msg_id, params):
    try:
        text, is_error = call_tool(params.get("name", ""), params.get("arguments") or {})
    except Exception as err:  # never let one call kill the server
        text, is_error = f"Internal error: {err}", True
    send({"jsonrpc": "2.0", "id": msg_id,
          "result": {"content": [{"type": "text", "text": text}], "isError": is_error}})


def handle(msg):
    method = msg.get("method")
    msg_id = msg.get("id")
    params = msg.get("params") or {}

    if msg_id is None:  # notification (initialized, cancelled, ...)
        return
    if method == "initialize":
        requested = params.get("protocolVersion")
        version = requested if requested in SUPPORTED_PROTOCOLS else SUPPORTED_PROTOCOLS[0]
        send({"jsonrpc": "2.0", "id": msg_id, "result": {
            "protocolVersion": version,
            "capabilities": {"tools": {"listChanged": False}},
            "serverInfo": {"name": "vibe-airbag", "version": "1.0.0"},
            "instructions": "Call acquire_file_lock before editing any file and release_file_lock after.",
        }})
    elif method == "ping":
        send({"jsonrpc": "2.0", "id": msg_id, "result": {}})
    elif method == "tools/list":
        send({"jsonrpc": "2.0", "id": msg_id, "result": {"tools": TOOLS}})
    elif method == "tools/call":
        # Acquire can block for a while; keep answering pings meanwhile.
        worker = threading.Thread(target=handle_call, args=(msg_id, params), daemon=True)
        _workers.append(worker)
        worker.start()
    elif method in ("resources/list", "prompts/list"):
        key = "resources" if method.startswith("resources") else "prompts"
        send({"jsonrpc": "2.0", "id": msg_id, "result": {key: []}})
    else:
        send({"jsonrpc": "2.0", "id": msg_id,
              "error": {"code": -32601, "message": f"Method not found: {method}"}})


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            send({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}})
            continue
        for item in msg if isinstance(msg, list) else [msg]:
            if isinstance(item, dict):
                handle(item)
    # stdin closed: answer the calls still in flight before exiting.
    for worker in _workers:
        worker.join(timeout=WAIT + 15)


if __name__ == "__main__":
    main()
