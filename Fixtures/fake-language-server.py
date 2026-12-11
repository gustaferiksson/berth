#!/usr/bin/python3
import json
import os
import sys

state = sys.argv[1]
with open(os.path.join(state, "pid.tmp"), "w") as pid:
    pid.write(str(os.getpid()))
os.replace(os.path.join(state, "pid.tmp"), os.path.join(state, "pid"))
diagnoses = os.path.exists(os.path.join(state, "marker"))


def read():
    length = 0
    while True:
        line = sys.stdin.buffer.readline()
        if not line:
            return None
        if not line.strip():
            break
        name, _, value = line.partition(b":")
        if name.strip().lower() == b"content-length":
            length = int(value)
    return json.loads(sys.stdin.buffer.read(length))


def send(message):
    body = json.dumps(dict(message, jsonrpc="2.0")).encode()
    sys.stdout.buffer.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
    sys.stdout.buffer.flush()


while (message := read()) is not None:
    method = message.get("method")
    if method == "exit":
        break
    if method == "initialize":
        send({"id": message["id"], "result": {"capabilities": {"textDocumentSync": 1}}})
    elif method in ("textDocument/didOpen", "textDocument/didChange") and diagnoses:
        uri = message["params"]["textDocument"]["uri"]
        diagnostic = {"range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 1}}, "severity": 1, "message": "stale setup from pid %d" % os.getpid()}
        send({"method": "textDocument/publishDiagnostics", "params": {"uri": uri, "diagnostics": [diagnostic]}})
    elif "id" in message:
        send({"id": message["id"], "result": None})
