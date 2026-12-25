"""Checks the real app while it runs in an iPhone simulator. The GitHub build starts it with the test token."""

import http.client
import json
import os
import time
import urllib.error
import urllib.request

PORT = 8787
TOKEN = os.environ["PHONE_MCP_TEST_TOKEN"]
RELAY = os.environ["PHONE_MCP_TEST_RELAY"]


def post(message, path="/mcp", **headers):
    connection = http.client.HTTPConnection("127.0.0.1", PORT, timeout=20)
    connection.request("POST", path, json.dumps(message), {"Authorization": f"Bearer {TOKEN}", **headers})
    answer = connection.getresponse()
    body = answer.read()
    return answer.status, json.loads(body) if body else None


def call(name, **arguments):
    status, answer = post({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": name, "arguments": arguments}})
    assert status == 200, status
    if "error" in answer:
        return True, answer["error"]["message"]
    return answer["result"]["isError"], answer["result"]["content"][0]["text"]


def check(name, passed, detail=""):
    print(f"ok   {name}" if passed else f"::error::{name}: {detail}", flush=True)
    if not passed:
        raise SystemExit(1)


for attempt in range(60):
    try:
        status, answer = post({"jsonrpc": "2.0", "id": "a", "method": "initialize", "params": {"protocolVersion": "2025-06-18"}})
        break
    except OSError:
        time.sleep(2)
else:
    check("app starts", False, "it never started listening")

check("initialize", status == 200 and answer["id"] == "a" and answer["result"]["protocolVersion"] == "2025-06-18", answer)
check("notification", post({"jsonrpc": "2.0", "method": "notifications/initialized"}) == (202, None))
check("wrong token", post({}, Authorization="Bearer wrong")[0] == 401)
check("web page", post({}, Origin="https://example.com")[0] == 403)
check("pairing closed", post({"name": "x", "code": "1"}, path="/pair")[0] == 403)

names = [t["name"] for t in post({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})[1]["result"]["tools"]]
check("only switched-on tools", "device_info" in names and "list_files" in names and "list_events" not in names, names)
check("switched-off tool", call("list_events")[0])

failed, text = call("device_info")
check("device_info", not failed and json.loads(text)["ios_version"], text)
check("write_file", call("write_file", path="notes/テスト.txt", content="こんにちは") == (False, "Saved テスト.txt."))
check("read_file", call("read_file", path="notes/テスト.txt") == (False, "こんにちは"))
failed, text = call("list_files")
check("list_files", not failed and [f["path"].startswith("notes/") for f in json.loads(text)] == [True], text)
for path in ("../Library/x.txt", "/../../x.txt", "notes/../../x.txt", ".", "notes/.."):
    check(f"outside path {path}", call("write_file", path=path, content="x")[0])
check("delete folder", call("delete_file", path="notes")[0])
check("delete_file", not call("delete_file", path="notes/テスト.txt")[0])
check("write_clipboard", not call("write_clipboard", text="hello")[0])
failed, text = call("compose_message", app="line", text="1+1 & あ?")
check("line link", not failed and "(https://line.me/R/share?text=1%2B1%20%26%20%E3%81%82%3F)" in text, text)
check("bad argument", call("set_brightness", percent="high")[0])


def claude(method, key=TOKEN, **params):
    """Asks through the online relay, as the Claude app does."""
    body = json.dumps({"jsonrpc": "2.0", "id": 5, "method": method, "params": params}).encode()
    request = urllib.request.Request(f"{RELAY}/mcp", body, {"Authorization": f"Bearer {key}", "Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=60) as answer:
        return json.loads(answer.read())["result"]


tools = []
for attempt in range(60):
    try:
        tools = [t["name"] for t in claude("tools/list")["tools"]]
    except OSError as error:
        tools = [repr(error)]
    if "device_info" in tools:
        break
    time.sleep(2)
check("relay knows the tools", "device_info" in tools and "list_events" not in tools, tools)
answer = claude("tools/call", name="device_info", arguments={})
check("call through the relay", not answer["isError"] and "ios_version" in answer["content"][0]["text"], answer)
try:
    claude("ping", key="wrong")
    check("relay refuses a wrong key", False, "it was accepted")
except urllib.error.HTTPError as error:
    check("relay refuses a wrong key", error.code == 401, error.code)
