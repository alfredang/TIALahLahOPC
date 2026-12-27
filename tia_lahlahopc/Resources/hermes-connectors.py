"""Hermes Agent's connectors for TIA LahLah OPC.

Runs on Hermes' own Python (HermesConnectors.swift starts it), so every call uses Hermes' logins,
hooks and tool code. No key or login is ever printed: only tool names, questions and results are.

One JSON object per line. In: {"id", "op": "list"} or {"id", "op": "call", "tool", "args", "approved"}.
Out: {"id", "connectors": [...]}, {"id", "ask": text, "remember": bool} when the owner has to allow
the call first (send it again with "approved": true), or {"id", "text", "isError"}.
"""
import json
import os
import sys
import threading
from concurrent.futures import ThreadPoolExecutor

# Hermes prints progress; standard output is for answers only.
answers = os.fdopen(os.dup(1), "w", encoding="utf-8")
os.dup2(2, 1)

import hermes_constants  # noqa: E402
from pathlib import Path  # noqa: E402

root = Path(hermes_constants.__file__).resolve().parent
from pm.environments import activate_dependencies  # noqa: E402

activate_dependencies(root)

SESSION = "tia-lahlah-opc"
TITLES = {"google_workspace": "Google Workspace", "mobile_device": "Hermes Mobile", "rea": "REA"}
# Hermes adds these four to every MCP server; they are not the server's own tools.
EXTRAS = {"list_resources", "read_resource", "list_prompts", "get_prompt"}

writing = threading.Lock()
loading = threading.Lock()
offered = {}  # tool name -> (connector, its own name on an MCP server or None)


def answer(message):
    with writing:
        answers.write(json.dumps(message, ensure_ascii=False, default=str) + "\n")
        answers.flush()


def title(name):
    return TITLES.get(name) or name.replace("_", " ").replace("-", " ").title()


def read():
    """Every connector Hermes has switched on, with the tools that work now."""
    import tools.schemas as schemas
    from hermes_cli.plugins import discover_plugins
    from tools.mcp.manager import discover_mcp_tools, get_mcp_status
    from tools.registry import registry

    discover_plugins()
    problems = {}
    try:
        discover_mcp_tools()
        for server in get_mcp_status():
            if not server.get("disabled"):
                problems[server["name"]] = None if server.get("connected") else str(server.get("error") or "not connected")[:300]
    except Exception as error:  # one broken server must not hide the others
        print("connectors:", error, file=sys.stderr)
    works = {d["function"]["name"]: d["function"] for d in
             schemas.get_tool_definitions(quiet_mode=True, skip_tool_search_assembly=True)}
    found = {name: [] for name in ["google_workspace", *problems]}
    offered.clear()
    for entry in registry.get_all_entries():
        toolset, tool = entry.toolset, works.get(entry.name)
        if tool is None:
            continue
        if toolset in ("google_workspace", "mobile_device"):
            connector, own, short = toolset, None, entry.name
        elif toolset.startswith("mcp-") and toolset[4:] in problems:
            connector = toolset[4:]
            own = short = entry.name.rsplit("__", 1)[-1] if entry.name.count("__") < 2 else entry.name.split("__", 2)[2]
            if own in EXTRAS:
                continue
        else:
            continue
        offered[entry.name] = (connector, own)
        found.setdefault(connector, []).append({
            "name": short, "tool": entry.name, "description": tool.get("description") or "",
            "schema": tool.get("parameters") or {"type": "object", "properties": {}}})
    return [{"name": name, "title": title(name), "tools": tools, "error": problems.get(name)}
            for name, tools in found.items() if tools or problems.get(name)]


def only_reads(connector, own):
    """Whether an MCP server says the tool changes nothing. Unknown counts as a change."""
    from tools.mcp import handlers
    for key, hints in handlers._store.tool_read_only_hints.items():
        if connector in (key if isinstance(key, tuple) else (key,)) and own in hints:
            return hints[own] is True
    return False


def call(request):
    from hermes_cli.plugins import _get_pre_tool_call_directive_details
    from tools.calls import handle_function_call

    tool, args, approved = request["tool"], request.get("args") or {}, request.get("approved") is True
    if tool not in offered:
        return {"text": "Hermes Agent does not offer this tool now.", "isError": True}
    connector, own = offered[tool]
    ids = {"session_id": SESSION, "tool_call_id": str(request["id"])}
    rule = _get_pre_tool_call_directive_details(tool, args, **ids)
    if rule.action == "block":
        return {"text": rule.message or "Hermes Agent blocked this.", "isError": True}
    if not approved:
        if rule.action == "approve":
            return {"ask": rule.message or f"{title(connector)} wants to run {tool}.", "remember": False}
        if own is not None and not only_reads(connector, own):
            return {"ask": f"{title(connector)} wants to run {own}. It may change something on this Mac or in the service.", "remember": True}
    if rule.modified_args is not None:
        args = rule.modified_args
    # The hooks ran just above, so they are not run twice.
    result = handle_function_call(tool, dict(args), skip_pre_tool_call_hook=True, **ids)
    text = result if isinstance(result, str) else json.dumps(result, ensure_ascii=False, default=str)
    failed = False
    try:
        value = json.loads(text)
        failed = isinstance(value, dict) and (bool(value.get("error")) or value.get("success") is False)
    except ValueError:
        pass
    return {"text": text, "isError": failed}


def handle(request):
    try:
        if request["op"] == "list":
            with loading:
                reply = {"connectors": read()}
        else:
            reply = call(request)
    except Exception as error:
        import traceback
        traceback.print_exc()
        reply = {"text": f"Hermes Agent: {error}", "isError": True}
    answer({"id": request["id"], **reply})


pool = ThreadPoolExecutor(max_workers=8)
for line in sys.stdin:
    try:
        message = json.loads(line)
    except ValueError:
        continue
    pool.submit(handle, message)

# The app closed the pipe or quit: stop the servers this process started, then go.
try:
    from tools.mcp.runtime import shutdown_mcp_servers
    shutdown_mcp_servers(timeout=5.0)
except Exception:
    pass
os._exit(0)
