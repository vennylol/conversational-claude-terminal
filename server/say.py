#!/usr/bin/env python3
"""Type a dictated message (stdin) into the Claude tab that is open in Herdr, and submit it.

Prints one line for windows/claude-voice.ahk: OK, BLOCKED (a question is waiting), NOCLAUDE or ERROR ...
Use --dry-run to see where a message would go without sending it.
"""
import json, os, re, shutil, subprocess, sys

# SSH commands often run with a short PATH, so look in ~/.local/bin as well
HERDR = os.environ.get("HERDR") or shutil.which("herdr") or os.path.expanduser("~/.local/bin/herdr")

def herdr(*args):
    r = subprocess.run([HERDR, *args], capture_output=True, text=True, timeout=8, stdin=subprocess.DEVNULL)
    return r.returncode, (r.stdout + r.stderr).strip()

def main():
    text = sys.stdin.buffer.read(100_000).decode("utf-8", "replace").lstrip("\ufeff")
    text = re.sub(r"[^\S\n]*\r?\n", "\n", text)
    text = "".join(c for c in text if c == "\n" or c.isprintable()).strip()
    if not text:
        return "ERROR empty message"
    code, out = herdr("pane", "list")
    if code:
        return "ERROR Herdr isn't answering"
    focused = [p for p in json.loads(out)["result"]["panes"] if p.get("focused")]
    if len(focused) != 1 or focused[0].get("agent") != "claude":
        return "NOCLAUDE"
    pane = focused[0]
    if pane.get("agent_status") == "blocked":
        return "BLOCKED"
    if "--dry-run" in sys.argv:
        return f"DRYRUN {pane['pane_id']} {pane.get('terminal_title_stripped')} {text!r}"
    code, out = herdr("agent", "prompt", pane["pane_id"], text)
    if code:
        return "BLOCKED" if "agent_blocked" in out else "ERROR " + " ".join(out.split())[:200]
    return "OK"

try:
    print(main())
except Exception as e:
    print("ERROR", type(e).__name__, e)
