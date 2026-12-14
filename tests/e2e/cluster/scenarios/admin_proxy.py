#!/usr/bin/env python3
"""Test-only Admin proxy for issue #20 external fault injection.

Modes:
  block-get       Hold GET (and any other safe read) until released, then 503.
  block-put       Forward GET; hold PUT until released, then 503. The PUT never
                  reaches APISIX.
  hold-response   Forward PUT, then hold the response until released. APISIX has
                  already applied the write while the Cycle is still blocked.

No request body, Admin key, or Certificate/key material is logged.
"""

import argparse
import http.client
import json
import os
import sys
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOG_LOCK = threading.Lock()
MODE = "block-put"
TARGET = None
RELEASE_FILE = ""
LOG_FILE = ""


def log_event(event, **fields):
    record = {
        "time": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "event": event,
        "mode": MODE,
    }
    record.update(fields)
    line = json.dumps(record, sort_keys=True)
    with LOG_LOCK:
        with open(LOG_FILE, "a", encoding="utf-8") as handle:
            handle.write(line + "\n")


def wait_for_release():
    while not os.path.exists(RELEASE_FILE):
        time.sleep(0.05)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_args):
        pass

    def read_body(self):
        length = int(self.headers.get("Content-Length", "0") or "0")
        if length <= 0:
            return b""
        return self.rfile.read(length)

    def send_payload(self, status, body, content_type="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        if body:
            self.wfile.write(body)

    def send_json(self, status, payload):
        self.send_payload(status, json.dumps(payload).encode("utf-8"))

    def forward(self, body):
        parsed = urllib.parse.urlsplit(TARGET)
        base_path = parsed.path.rstrip("/")
        path = base_path + self.path
        headers = {}
        for name in ("X-API-KEY", "Content-Type", "Accept"):
            value = self.headers.get(name)
            if value is not None:
                headers[name] = value
        headers["Content-Length"] = str(len(body))
        connection = http.client.HTTPConnection(
            parsed.hostname, parsed.port or 80, timeout=30
        )
        try:
            connection.request(self.command, path, body=body, headers=headers)
            response = connection.getresponse()
            response_body = response.read()
            response_headers = [
                (name, value)
                for name, value in response.getheaders()
                if name.lower()
                not in ("connection", "transfer-encoding", "content-length")
            ]
            return response.status, response_headers, response_body
        finally:
            connection.close()

    def relay(self, status, headers, body):
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        if body:
            self.wfile.write(body)

    def handle_read(self):
        body = self.read_body()
        if MODE == "block-get":
            log_event("read-blocked", method=self.command, path=self.path)
            wait_for_release()
            self.send_json(503, {"error": "read released by scenario"})
            return
        try:
            status, headers, response_body = self.forward(body)
        except Exception as error:  # noqa: BLE001 - test proxy reports failure
            log_event(
                "forward-error",
                method=self.command,
                path=self.path,
                error=str(error),
            )
            self.send_json(502, {"error": "upstream unavailable"})
            return
        log_event(
            "read-forwarded",
            method=self.command,
            path=self.path,
            status=status,
        )
        self.relay(status, headers, response_body)

    def handle_write(self):
        body = self.read_body()
        if MODE == "block-put":
            log_event("put-blocked", method=self.command, path=self.path)
            wait_for_release()
            self.send_json(503, {"error": "PUT released by scenario"})
            return
        try:
            status, headers, response_body = self.forward(body)
        except Exception as error:  # noqa: BLE001 - test proxy reports failure
            log_event(
                "forward-error",
                method=self.command,
                path=self.path,
                error=str(error),
            )
            self.send_json(502, {"error": "upstream unavailable"})
            return
        if MODE == "hold-response":
            log_event(
                "put-forwarded",
                method=self.command,
                path=self.path,
                status=status,
            )
            wait_for_release()
        self.relay(status, headers, response_body)

    def do_GET(self):
        self.handle_read()

    def do_HEAD(self):
        self.handle_read()

    def do_PUT(self):
        self.handle_write()

    def do_POST(self):
        self.handle_write()

    def do_PATCH(self):
        self.handle_write()

    def do_DELETE(self):
        self.handle_write()


def main():
    global MODE, TARGET, RELEASE_FILE, LOG_FILE
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--mode",
        required=True,
        choices=("block-get", "block-put", "hold-response"),
    )
    parser.add_argument("--target", required=True)
    parser.add_argument("--port-file", required=True)
    parser.add_argument("--release-file", required=True)
    parser.add_argument("--log", required=True)
    args = parser.parse_args()

    MODE = args.mode
    TARGET = args.target
    RELEASE_FILE = args.release_file
    LOG_FILE = args.log
    if os.path.exists(RELEASE_FILE):
        os.unlink(RELEASE_FILE)

    server = ThreadingHTTPServer(("0.0.0.0", 0), Handler)
    server.daemon_threads = True
    port = server.server_address[1]
    port_tmp = args.port_file + ".tmp"
    with open(port_tmp, "w", encoding="ascii") as handle:
        handle.write(str(port))
    os.replace(port_tmp, args.port_file)
    log_event("proxy-listening", port=port, target=TARGET)
    try:
        server.serve_forever(poll_interval=0.05)
    finally:
        server.server_close()


if __name__ == "__main__":
    main()