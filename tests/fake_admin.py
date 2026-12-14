#!/usr/bin/env python3
"""Tiny stateful Admin API double for bats; test-host only."""

import json
import os
import subprocess
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

state = sys.argv[1]


def read_text(name, default):
    try:
        with open(os.path.join(state, name), encoding="utf-8") as handle:
            return handle.read()
    except FileNotFoundError:
        return default


class Handler(BaseHTTPRequestHandler):
    def handle_request(self):
        length = int(self.headers.get("Content-Length", "0"))
        request_body = self.rfile.read(length).decode("utf-8", "replace")
        record = {
            "method": self.command,
            "path": self.path,
            "api_key": self.headers.get("X-API-KEY", ""),
            "body": request_body,
        }
        with open(os.path.join(state, "requests.jsonl"), "a", encoding="utf-8") as log:
            log.write(json.dumps(record) + "\n")

        if self.command == "PUT":
            hook = read_text("put_hook", "")
            if hook:
                subprocess.call(["/bin/sh", "-c", hook], env=os.environ.copy())

        suffix = self.command.lower()
        delay = float(read_text("delay_" + suffix, read_text("delay", "0")) or "0")
        if delay:
            time.sleep(delay)
        status = int(read_text("status_" + suffix, read_text("status", "200")) or "200")
        response_body = read_text("body_" + suffix, read_text("body", "{}")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(response_body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(response_body)

    do_GET = handle_request
    do_PUT = handle_request
    do_HEAD = handle_request

    def log_message(self, _format, *args):
        pass


server = HTTPServer(("127.0.0.1", 0), Handler)
with open(os.path.join(state, "port"), "w", encoding="utf-8") as handle:
    handle.write(str(server.server_port))
server.serve_forever()