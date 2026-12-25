"""Tests pc/phone_mcp.py against a stand-in for the iPhone and for Apple's USB service."""

import io
import json
import pathlib
import plistlib
import socket
import struct
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).parent.parent / "pc"))
import phone_mcp  # noqa: E402

TOKEN = "t" * 64
TOOLS = [{"name": "steps", "description": "Steps", "inputSchema": {"type": "object"}}]


class Phone(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path == "/pair":
            return self.answer(200, {"token": TOKEN, "addresses": [], "port": phone_mcp.PORT})
        if self.headers["Authorization"] != f"Bearer {TOKEN}":
            return self.answer(401, {})
        if body["method"] == "tools/list":
            result = {"tools": TOOLS}
        else:
            result = {"content": [{"type": "text", "text": "歩数 " + body["params"]["name"]}], "isError": False}
        self.answer(200, {"jsonrpc": "2.0", "id": body["id"], "result": result})

    def answer(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


class Mux:
    """Speaks just enough of Apple's USB protocol, then passes the bytes through to the phone."""

    def __init__(self, phone_port):
        self.phone_port = phone_port
        self.asked_port = None
        self.listener = socket.create_server(("127.0.0.1", 0))
        self.address = self.listener.getsockname()
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                client, _ = self.listener.accept()
            except OSError:
                return
            threading.Thread(target=self.client, args=(client,), daemon=True).start()

    def client(self, client):
        size = struct.unpack("<IIII", phone_mcp._read(client, 16))[0]
        message = plistlib.loads(phone_mcp._read(client, size - 16))
        if message["MessageType"] == "ListDevices":
            self.reply(client, {"DeviceList": [{"DeviceID": 7, "Properties": {"ConnectionType": "USB"}}]})
            client.close()
            return
        self.asked_port = socket.ntohs(message["PortNumber"])
        self.reply(client, {"MessageType": "Result", "Number": 0})
        phone = socket.create_connection(("127.0.0.1", self.phone_port))
        threading.Thread(target=self.copy, args=(client, phone), daemon=True).start()
        self.copy(phone, client)

    @staticmethod
    def reply(client, value):
        body = plistlib.dumps(value)
        client.sendall(struct.pack("<IIII", 16 + len(body), 1, 8, 1) + body)

    @staticmethod
    def copy(source, target):
        try:
            while data := source.recv(65536):
                target.sendall(data)
            target.shutdown(socket.SHUT_WR)
        except OSError:
            pass


class BridgeTest(unittest.TestCase):
    def setUp(self):
        phone = ThreadingHTTPServer(("127.0.0.1", 0), Phone)
        threading.Thread(target=phone.serve_forever, daemon=True).start()
        self.addCleanup(phone.server_close)
        self.addCleanup(phone.shutdown)
        self.phone_port = phone.server_port
        self.mux = Mux(self.phone_port)
        self.addCleanup(self.mux.listener.close)
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.config = pathlib.Path(folder.name) / "config.json"
        for name, value in {"MUX": self.mux.address, "CONFIG": self.config}.items():
            patch = mock.patch.object(phone_mcp, name, value)
            patch.start()
            self.addCleanup(patch.stop)

    def save(self, **changes):
        self.config.write_text(json.dumps({"token": TOKEN, "addresses": [], "port": self.phone_port, **changes}))

    def unplug(self):
        self.mux.listener.close()

    def talk(self, *messages):
        output = io.StringIO()
        phone_mcp.Server(output).run([json.dumps(m) for m in messages])
        return {m["id"]: m for m in map(json.loads, output.getvalue().splitlines())}

    def test_pairs_and_calls_over_usb(self):
        with mock.patch("builtins.print"):
            phone_mcp.pair()
        answers = self.talk(
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18"}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
            {"jsonrpc": "2.0", "id": "three", "method": "tools/call", "params": {"name": "steps", "arguments": {}}},
        )
        self.assertEqual(self.mux.asked_port, phone_mcp.PORT)
        self.assertTrue(answers[1]["result"]["capabilities"]["tools"]["listChanged"])
        self.assertEqual([t["name"] for t in answers[2]["result"]["tools"]], ["steps", "phone_status"])
        self.assertEqual(answers["three"]["result"]["content"][0]["text"], "歩数 steps")

    def test_uses_wifi_without_the_cable(self):
        self.save(addresses=["127.0.0.1"])
        self.unplug()
        self.assertIn("steps", phone_mcp.status_text())

    def test_phone_away(self):
        self.save()
        self.unplug()
        answers = self.talk(
            {"jsonrpc": "2.0", "id": 1, "method": "tools/list"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "steps"}},
        )
        self.assertEqual([t["name"] for t in answers[1]["result"]["tools"]], ["phone_status"])
        self.assertTrue(answers[2]["result"]["isError"])

    def test_not_paired_or_token_refused(self):
        self.assertIn("not paired", phone_mcp.status_text())
        self.save(token="old")
        self.assertIn("Pair it again", phone_mcp.status_text())

    def test_unknown_method(self):
        self.assertEqual(self.talk({"jsonrpc": "2.0", "id": 1, "method": "nope"})[1]["error"]["code"], -32601)


if __name__ == "__main__":
    unittest.main()
