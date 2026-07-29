#!/usr/bin/env python3
"""Dependency-free HTTP adapter for the jq simulation."""

from __future__ import annotations

import json
import os
import subprocess
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

PROJECT_DIR = Path(__file__).resolve().parent.parent
PUBLIC_DIR = Path(os.environ.get("PUBLIC_DIR", PROJECT_DIR / "public")).resolve()
MODEL_FILE = Path(os.environ.get("MODEL_FILE", PROJECT_DIR / "src" / "model.jq"))
JQ_BIN = os.environ.get("JQ", "jq")

PARAMETERS = {
    "duration_seconds",
    "requests_per_second",
    "deep_route_percent",
    "batch_route_percent",
    "shallow_route_hops",
    "batch_route_hops",
    "deep_route_hops",
    "initial_baggage_bytes",
    "initial_baggage_members",
    "bytes_added_per_hop_before",
    "bytes_added_per_hop_after",
    "members_added_per_hop",
    "other_header_bytes",
    "proxy_header_limit_bytes",
    "safety_margin_bytes",
    "rollout_start_second",
    "rollout_seconds",
}

STATIC_ROUTES = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/styles.css": ("styles.css", "text/css; charset=utf-8"),
    "/app.js": ("app.js", "text/javascript; charset=utf-8"),
}


def simulation(query: str) -> bytes:
    values = parse_qs(query, keep_blank_values=False, max_num_fields=40)
    parameters = {}
    for key in sorted(PARAMETERS):
        if key not in values:
            continue
        value = values[key][0]
        if value.isascii() and value.isdecimal() and len(value) <= 9:
            parameters[key] = int(value)

    result = subprocess.run(
        [
            JQ_BIN,
            "--null-input",
            "--compact-output",
            "--argjson",
            "params",
            json.dumps(parameters, separators=(",", ":")),
            "--from-file",
            str(MODEL_FILE),
        ],
        check=True,
        capture_output=True,
        timeout=8,
    )
    json.loads(result.stdout)
    return result.stdout


class LabHandler(BaseHTTPRequestHandler):
    server_version = "TelemetryLab/1.0"
    sys_version = ""
    protocol_version = "HTTP/1.1"

    def send_body(
        self,
        status: HTTPStatus,
        content_type: str,
        body: bytes,
        *,
        head_only: bool = False,
    ) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'self'; connect-src 'self'; img-src 'self' data:; "
            "style-src 'self'; script-src 'self'; base-uri 'none'; "
            "form-action 'none'; frame-ancestors 'none'",
        )
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header(
            "Permissions-Policy", "camera=(), microphone=(), geolocation=()"
        )
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.end_headers()
        if not head_only:
            self.wfile.write(body)

    def route(self, *, head_only: bool = False) -> None:
        target = urlsplit(self.path)
        if target.path == "/health":
            self.send_body(
                HTTPStatus.OK,
                "application/json; charset=utf-8",
                b'{"runtime":"jq","status":"ok"}\n',
                head_only=head_only,
            )
            return

        if target.path == "/api/simulate":
            try:
                body = simulation(target.query)
            except (
                OSError,
                subprocess.SubprocessError,
                json.JSONDecodeError,
            ):
                self.send_body(
                    HTTPStatus.INTERNAL_SERVER_ERROR,
                    "application/json; charset=utf-8",
                    b'{"error":"simulation unavailable"}\n',
                    head_only=head_only,
                )
                return
            self.send_body(
                HTTPStatus.OK,
                "application/json; charset=utf-8",
                body,
                head_only=head_only,
            )
            return

        if target.path in STATIC_ROUTES:
            filename, content_type = STATIC_ROUTES[target.path]
            try:
                body = (PUBLIC_DIR / filename).read_bytes()
            except OSError:
                self.send_body(
                    HTTPStatus.INTERNAL_SERVER_ERROR,
                    "application/json; charset=utf-8",
                    b'{"error":"asset unavailable"}\n',
                    head_only=head_only,
                )
                return
            self.send_body(
                HTTPStatus.OK, content_type, body, head_only=head_only
            )
            return

        self.send_body(
            HTTPStatus.NOT_FOUND,
            "application/json; charset=utf-8",
            b'{"error":"not found"}\n',
            head_only=head_only,
        )

    def do_GET(self) -> None:
        self.route()

    def do_HEAD(self) -> None:
        self.route(head_only=True)

    def do_POST(self) -> None:
        self.send_body(
            HTTPStatus.METHOD_NOT_ALLOWED,
            "application/json; charset=utf-8",
            b'{"error":"method not allowed"}\n',
        )

    def log_message(self, message: str, *args: object) -> None:
        print(f"[http] {self.address_string()} {message % args}", flush=True)


def main() -> None:
    port = int(os.environ.get("PORT", "8080"))
    server = ThreadingHTTPServer(("0.0.0.0", port), LabHandler)
    server.daemon_threads = True
    print(f"baggage-budget-lab listening on 0.0.0.0:{port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
