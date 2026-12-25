"""Tests relay/main.py with a stand-in for Firebase and the phone. Needs Flask."""

import hashlib
import json
import os
import pathlib
import sys
import threading
import time
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).parent.parent / "relay"))
import main as relay  # noqa: E402


class Database:
    """Keeps values by path, as Firebase does for the relay."""

    def __init__(self):
        self.values = {}
        self.lock = threading.Lock()

    def node(self, path):
        database = self

        class Node:
            def get(self):
                with database.lock:
                    return database.values.get(path)

            def set(self, value):
                with database.lock:
                    database.values[path] = value

            def delete(self):
                with database.lock:
                    database.values.pop(path, None)

        return Node()


class RelayTest(unittest.TestCase):
    def setUp(self):
        self.database = Database()
        settings = {f"{n}_KEY_HASH": hashlib.sha256(f"{n}-key".encode()).hexdigest() for n in ("CLAUDE", "PHONE")}
        for patch in (
            mock.patch.object(relay, "node", self.database.node),
            mock.patch.object(relay, "phone_sign_in", lambda: ("sign-in", 3600)),
            mock.patch.object(relay, "START_SECONDS", 1),
            mock.patch.object(relay, "ANSWER_SECONDS", 5),
            mock.patch.object(relay, "POLL_SECONDS", 0.05),
            mock.patch.dict(os.environ, {**settings, "FIREBASE_DB_URL": "https://db.example/"}),
        ):
            patch.start()
            self.addCleanup(patch.stop)
        self.web = relay.app.test_client()

    def ask(self, method, key="CLAUDE-key", request_id=1, **params):
        message = {"jsonrpc": "2.0", "method": method, "params": params}
        if request_id is not None:
            message["id"] = request_id
        return self.web.post("/mcp", json=message, headers={"Authorization": f"Bearer {key}"})

    def phone(self, delay=0.0):
        """Answers the first request like the app does."""

        def run():
            while True:
                with self.database.lock:
                    found = [(p, v) for p, v in self.database.values.items() if p.startswith("requests/")]
                if found:
                    break
                time.sleep(0.02)
            path, value = found[0]
            answer = self.database.node(path.replace("requests/", "answers/"))
            answer.set({"started": True})
            time.sleep(delay)
            name = json.loads(value["message"])["params"]["name"]
            result = {"content": [{"type": "text", "text": f"歩数 {name}"}], "isError": False}
            answer.set({"body": json.dumps({"jsonrpc": "2.0", "id": 1, "result": result})})

        threading.Thread(target=run, daemon=True).start()

    def test_keys(self):
        for key in ("", "wrong", "PHONE-key"):
            self.assertEqual(self.ask("ping", key=key).status_code, 401)
        self.assertEqual(self.web.post("/mcp", json={}).status_code, 401)
        self.assertEqual(self.web.post("/session", headers={"Authorization": "Bearer CLAUDE-key"}).status_code, 401)

    def test_session(self):
        answer = self.web.post("/session", headers={"Authorization": "Bearer PHONE-key"}).get_json()
        self.assertEqual(answer, {"database": "https://db.example/phoneMcp", "token": "sign-in", "seconds": 3600})

    def test_start_and_list(self):
        self.assertEqual(self.ask("initialize", protocolVersion="2025-06-18").get_json()["result"]["protocolVersion"], "2025-06-18")
        self.assertEqual(self.ask("notifications/initialized", request_id=None).status_code, 202)
        self.assertEqual(self.ask("tools/list").get_json()["result"]["tools"], [])
        self.database.node("tools").set(json.dumps([{"name": "steps"}]))
        self.assertEqual(self.ask("tools/list").get_json()["result"]["tools"], [{"name": "steps"}])
        self.assertEqual(self.ask("nope").get_json()["error"]["code"], -32601)

    def test_call_waits_for_an_approval_and_leaves_nothing_behind(self):
        self.phone(delay=1.5)  # longer than START_SECONDS
        answer = self.ask("tools/call", request_id="abc", name="steps", arguments={}).get_json()
        self.assertEqual((answer["id"], answer["result"]["content"][0]["text"]), ("abc", "歩数 steps"))
        self.assertEqual(self.database.values, {})

    def test_phone_away(self):
        answer = self.ask("tools/call", name="steps", arguments={}).get_json()
        self.assertTrue(answer["result"]["isError"])
        self.assertIn("open the Phone MCP app", answer["result"]["content"][0]["text"])
        self.assertEqual(self.database.values, {})


if __name__ == "__main__":
    unittest.main()
