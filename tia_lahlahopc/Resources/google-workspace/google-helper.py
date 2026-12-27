"""Google Workspace tools for TIA LahLah OPC. GoogleWorkspace.swift starts this.

One JSON object per line, both ways. The app sends {"id", "op": "list"} or {"id", "op": "call", "tool",
"args", "approved"}, and gets {"id", "tools": [...]}, {"id", "ask": text} when the owner has to allow
the call first (send it again with "approved": true), or {"id", "text", "isError"}.

This process has no sign-in and no network code: for each call to Google it sends {"http": n, "method",
"url", "body", "timeout"} and the app answers {"http": n, "status", "headers", "base64"} or
{"http": n, "problem": text, "signIn": bool}.
"""
import base64
import json
import os
import sys
import threading
from concurrent.futures import ThreadPoolExecutor

answers = os.fdopen(os.dup(1), "w", encoding="utf-8")
os.dup2(2, 1)

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from workspace import client, hooks, tools  # noqa: E402

lock = threading.Lock()
waiting = {}
count = 0


def say(message):
    with lock:
        answers.write(json.dumps(message, ensure_ascii=False, default=str) + "\n")
        answers.flush()


def transport(method, url, body, timeout):
    global count
    done = threading.Event()
    with lock:
        count += 1
        number = count
        waiting[number] = [done, None]
    say({"http": number, "method": method, "url": url, "body": body, "timeout": timeout})
    if not done.wait(timeout + 30):
        waiting.pop(number, None)
        raise client.WorkspaceError("network", "Google did not answer in time.", hint="Check the network connection and retry.")
    answer = waiting.pop(number)[1]
    if "status" not in answer:
        code = "not_connected" if answer.get("signIn") else "network"
        raise client.WorkspaceError(code, answer.get("problem") or "Could not reach Google.", hint=client.SIGN_IN_COMMAND if answer.get("signIn") else "")
    return client.Response(answer["status"], answer.get("headers") or {}, base64.b64decode(answer.get("base64") or ""))


client.transport = transport


def call(request):
    name, args = request["tool"], request.get("args") or {}
    handler = tools._HANDLERS.get(name)
    if handler is None:
        return {"text": f"Google Workspace has no tool named {name}.", "isError": True}
    rule = hooks.pre_tool_call(name, args)
    if rule and request.get("approved") is not True:
        return {"ask": rule["message"]}
    text = tools._wrap(handler)(args)
    return {"text": text, "isError": json.loads(text).get("ok") is False}


def handle(request):
    try:
        if request["op"] == "list":
            reply = {"tools": [{"name": s["name"], "description": s.get("description") or "",
                                "schema": s.get("parameters") or {"type": "object", "properties": {}},
                                "readOnly": hooks.only_reads(s["name"])}
                               for s in tools.SCHEMAS if s["name"] in tools._HANDLERS]}
        else:
            reply = call(request)
    except Exception as error:  # an answer must always go back
        reply = {"text": f"Google Workspace: {type(error).__name__}: {error}", "isError": True}
    say({"id": request["id"], **reply})


pool = ThreadPoolExecutor(max_workers=8)
for line in sys.stdin:
    try:
        message = json.loads(line)
    except ValueError:
        continue
    if "http" in message:
        slot = waiting.get(message["http"])
        if slot:
            slot[1] = message
            slot[0].set()
    else:
        pool.submit(handle, message)
os._exit(0)
