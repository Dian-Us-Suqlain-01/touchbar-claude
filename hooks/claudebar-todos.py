#!/usr/bin/env python3
"""Touchbar Claude: keeps Claude's to-do list progress for the Touch Bar.

Called by claudebar-hook.sh after TodoWrite, TaskCreate or TaskUpdate, with the hook's JSON on stdin.
Keeps the list in todos/<session>.json and writes todos/<session> as one line:
    <done> <total> <what Claude is doing now>
"""
import json
import os
import sys

base = os.path.expanduser("~/.claude/claudebar/todos")


def main():
    try:
        hook = json.load(sys.stdin)
    except ValueError:
        return
    sid = "".join(ch for ch in str(hook.get("session_id") or "default") if ch.isalnum() or ch in "-_")
    tool = hook.get("tool_name", "")
    inp = hook.get("tool_input") or {}
    os.makedirs(base, exist_ok=True)
    state_path = os.path.join(base, sid + ".json")
    try:
        with open(state_path) as f:
            tasks = json.load(f)
    except (OSError, ValueError):
        tasks = {}

    if tool == "TodoWrite":
        tasks = {}
        for i, t in enumerate(inp.get("todos") or []):
            tasks[str(i)] = {"subject": t.get("content", ""), "active": t.get("activeForm", ""),
                             "status": t.get("status", "pending")}
    elif tool == "TaskCreate":
        resp = hook.get("tool_response")
        tid = find_id(resp) or str(len(tasks) + 1)
        tasks[tid] = {"subject": inp.get("subject", ""), "active": inp.get("activeForm", ""), "status": "pending"}
    elif tool == "TaskUpdate":
        tid = str(inp.get("taskId") or inp.get("id") or "")
        if tid in tasks:
            t = tasks[tid]
            if inp.get("status") == "deleted":
                del tasks[tid]
            else:
                for key, src in (("status", "status"), ("subject", "subject"), ("active", "activeForm")):
                    if inp.get(src):
                        t[key] = inp[src]
    else:
        return

    with open(state_path + ".tmp", "w") as f:
        json.dump(tasks, f)
    os.replace(state_path + ".tmp", state_path)

    items = list(tasks.values())
    done = sum(1 for t in items if t.get("status") == "completed")
    now = next((t for t in items if t.get("status") == "in_progress"), None)
    label = (now.get("active") or now.get("subject")) if now else ""
    label = " ".join(str(label).split())[:60]
    line_path = os.path.join(base, sid)
    with open(line_path + ".tmp", "w") as f:
        f.write(f"{done} {len(items)} {label}\n")
    os.replace(line_path + ".tmp", line_path)


def find_id(resp):
    """The new task's id from TaskCreate's result, wherever it is."""
    if isinstance(resp, dict):
        for key in ("taskId", "id"):
            if isinstance(resp.get(key), (str, int)):
                return str(resp[key])
        for v in resp.values():
            found = find_id(v)
            if found:
                return found
    elif isinstance(resp, str):
        import re
        m = re.search(r"[Tt]ask #?(\d+)", resp)
        return m.group(1) if m else None
    return None


if __name__ == "__main__":
    main()
