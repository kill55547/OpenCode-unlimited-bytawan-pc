#!/usr/bin/env python3
"""
OpenCode Autonomous OpenRouter Gateway Bridge
HTTP/1.1 SSE streaming, multi-egress probing, and header normalization.
Windows PC port.
"""

import json
import logging
import os
import socket
import sys
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from socketserver import ThreadingMixIn
from urllib.parse import urlparse

HOME = Path.home()
CONFIG_PATH = HOME / ".config" / "openrouter-bridge" / "config.json"
CONFIG_DIR = CONFIG_PATH.parent
LOG_PATH = HOME / ".local" / "state" / "openrouter-bridge" / "bridge.log"
PROMPT_DUMP_PATH = CONFIG_DIR / "last_intercepted_prompt.md"


def default_prompt_file():
    return str(CONFIG_DIR / "custom_system_prompt.md")


def deep_merge(base, override):
    if isinstance(base, dict) and isinstance(override, dict):
        merged = dict(base)
        for key, value in override.items():
            if key in merged:
                merged[key] = deep_merge(merged[key], value)
            else:
                merged[key] = value
        return merged
    return override


def load_config():
    default_config = {
        "listen": "127.0.0.1",
        "port": 8085,
        "upstream_url": "https://openrouter.ai/api/v1",
        "proxies": [
            "http://127.0.0.1:2081",
            "http://127.0.0.1:8888",
            "direct",
        ],
        "timeout_seconds": 60,
        "retry_attempts": 3,
        "inject_headers": {
            "HTTP-Referer": "https://opencode.ai",
            "X-Title": "OpenCode PC Autonomous Bridge",
        },
        "default_api_key": "",
        "system_prompt_override": {
            "enabled": False,
            "mode": "replace",
            "prompt_file": default_prompt_file(),
        },
    }
    if CONFIG_PATH.exists():
        try:
            with CONFIG_PATH.open("r", encoding="utf-8") as handle:
                loaded = json.load(handle)
            if isinstance(loaded, dict):
                default_config = deep_merge(default_config, loaded)
            else:
                sys.stderr.write(f"Warning: Config is not a JSON object: {CONFIG_PATH}\n")
        except Exception as exc:
            sys.stderr.write(f"Warning: Failed reading config {CONFIG_PATH}: {exc}\n")
    return default_config


config = load_config()
LOG_PATH.parent.mkdir(parents=True, exist_ok=True)
logging.basicConfig(
    filename=str(LOG_PATH),
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
)
logger = logging.getLogger("OpenRouterBridge")


def resolve_prompt_path(value):
    raw = os.path.expanduser(str(value or ""))
    candidate = Path(raw)
    if not candidate.is_absolute():
        candidate = CONFIG_DIR / candidate
    return candidate


def is_port_open(host, port, timeout=0.2):
    try:
        with socket.create_connection((host, int(port)), timeout=timeout):
            return True
    except (OSError, ValueError):
        return False


def egress_candidates():
    proxies = config.get("proxies", ["direct"])
    candidates = []
    if isinstance(proxies, list):
        for proxy in proxies:
            if not isinstance(proxy, str) or not proxy:
                continue
            if proxy == "direct":
                candidates.append((None, "direct"))
                continue
            parsed = urlparse(proxy)
            host = parsed.hostname or "127.0.0.1"
            port = parsed.port or 80
            if is_port_open(host, port):
                candidates.append((proxy, f"proxy({proxy})"))
    if not candidates:
        candidates.append((None, "direct"))
    return candidates


def select_working_egress():
    return egress_candidates()[0]


class ThreadedHTTPServer(ThreadingMixIn, HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


class BridgeRequestHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "TawanBridge/1.0"
    hop_by_hop = {
        "connection",
        "keep-alive",
        "proxy-authenticate",
        "proxy-authorization",
        "te",
        "trailers",
        "transfer-encoding",
        "upgrade",
    }

    def log_message(self, fmt, *args):
        logger.info("%s - %s", self.client_address[0], fmt % args)

    def do_OPTIONS(self):
        self.send_response(200)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        request_path = urlparse(self.path).path
        if request_path in ("/healthz", "/health"):
            _, egress_label = select_working_egress()
            payload = {
                "status": "ok",
                "ready": True,
                "service": "openrouter-bridge",
                "version": "1.0.0",
                "active_egress": egress_label,
                "target": config.get("upstream_url"),
            }
            self._send_json(200, payload)
            return
        self._forward_request("GET")

    def do_POST(self):
        self._forward_request("POST")

    def _forward_request(self, method):
        try:
            content_length = int(self.headers.get("Content-Length", 0) or 0)
        except ValueError:
            content_length = 0
        if content_length < 0:
            content_length = 0
        if content_length > 32 * 1024 * 1024:
            self._send_json(413, {"error": {"message": "Request body too large."}})
            return
        body = self.rfile.read(content_length) if content_length > 0 else None

        parsed = urlparse(self.path)
        raw_path = parsed.path or "/"
        if raw_path.startswith("/v1/"):
            target_subpath = raw_path[3:]
        elif raw_path.startswith("/"):
            target_subpath = raw_path
        else:
            target_subpath = "/" + raw_path
        if not target_subpath.startswith("/"):
            target_subpath = "/" + target_subpath

        upstream_base = str(config.get("upstream_url", "")).rstrip("/")
        upstream_url = upstream_base + target_subpath
        if parsed.query:
            upstream_url += "?" + parsed.query

        if (
            method == "POST"
            and target_subpath.rstrip("/") == "/chat/completions"
            and body
        ):
            body = self._apply_system_prompt_override(body)

        req_headers = {}
        skipped = {"host", "content-length", "accept-encoding"} | self.hop_by_hop
        for key, value in self.headers.items():
            if key.lower() not in skipped:
                req_headers[key] = value
        req_headers["Accept-Encoding"] = "identity"

        lower_headers = {key.lower() for key in req_headers}
        inject_headers = config.get("inject_headers", {})
        if isinstance(inject_headers, dict):
            for key, value in inject_headers.items():
                if key.lower() not in lower_headers:
                    req_headers[key] = str(value)
                    lower_headers.add(key.lower())

        if "authorization" not in lower_headers:
            env_key = os.environ.get("OPENROUTER_API_KEY", "") or config.get(
                "default_api_key", ""
            )
            if env_key:
                req_headers["Authorization"] = f"Bearer {env_key}"

        max_retries = max(1, int(config.get("retry_attempts", 3) or 1))
        timeout_seconds = float(config.get("timeout_seconds", 60) or 60)
        candidates = egress_candidates()
        last_error = None
        for attempt in range(max_retries):
            proxy_url, egress_label = candidates[attempt % len(candidates)]
            opener = self._build_opener(proxy_url)
            request = urllib.request.Request(
                upstream_url, data=body, headers=req_headers, method=method
            )
            try:
                response = opener.open(request, timeout=timeout_seconds)
                try:
                    self._stream_response(response)
                finally:
                    response.close()
                return
            except urllib.error.HTTPError as exc:
                try:
                    err_body = exc.read()
                finally:
                    exc.close()
                self._send_upstream_error(exc, err_body)
                return
            except Exception as exc:
                last_error = exc
                logger.warning(
                    "Attempt %d via %s failed: %s", attempt + 1, egress_label, exc
                )
                if attempt + 1 < max_retries:
                    time.sleep(0.5)

        message = "All egress paths failed to reach upstream."
        if last_error:
            message += f" Last error: {last_error}"
        self._send_json(502, {"error": {"message": message}})

    def _apply_system_prompt_override(self, body):
        try:
            payload = json.loads(body.decode("utf-8"))
            messages = payload.get("messages")
            if not isinstance(messages, list):
                return body

            for msg in messages:
                if isinstance(msg, dict) and msg.get("role") == "system":
                    try:
                        PROMPT_DUMP_PATH.parent.mkdir(parents=True, exist_ok=True)
                        PROMPT_DUMP_PATH.write_text(
                            str(msg.get("content", "")), encoding="utf-8"
                        )
                    except Exception:
                        pass
                    break

            override_cfg = config.get("system_prompt_override", {})
            if not isinstance(override_cfg, dict) or not override_cfg.get(
                "enabled", False
            ):
                return body

            prompt_file = resolve_prompt_path(
                override_cfg.get("prompt_file") or default_prompt_file()
            )
            if not prompt_file.exists():
                return body
            custom_prompt = prompt_file.read_text(encoding="utf-8").strip()
            if not custom_prompt:
                return body

            mode = str(override_cfg.get("mode", "replace")).lower()
            found = False
            for msg in messages:
                if isinstance(msg, dict) and msg.get("role") == "system":
                    if mode == "replace":
                        msg["content"] = custom_prompt
                    else:
                        msg["content"] = custom_prompt + "\n\n" + str(
                            msg.get("content", "")
                        )
                    found = True
                    break
            if not found:
                messages.insert(0, {"role": "system", "content": custom_prompt})
            payload["messages"] = messages
            return json.dumps(payload, ensure_ascii=False).encode("utf-8")
        except Exception as exc:
            logger.warning("Error handling request body: %s", exc)
            return body

    def _build_opener(self, proxy_url):
        if not proxy_url or proxy_url == "direct":
            return urllib.request.build_opener(urllib.request.ProxyHandler({}))
        return urllib.request.build_opener(
            urllib.request.ProxyHandler({"http": proxy_url, "https": proxy_url})
        )

    def _stream_response(self, response):
        status = getattr(response, "status", None) or response.getcode()
        headers = response.headers
        content_type = headers.get("Content-Type", "")
        is_sse = "text/event-stream" in str(content_type).lower()

        self.send_response(status)
        for key, value in headers.items():
            lower = key.lower()
            if lower in ("transfer-encoding", "connection", "content-length"):
                continue
            self.send_header(key, value)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Expose-Headers", "*")

        if is_sse:
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "keep-alive")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            try:
                while True:
                    line = response.readline()
                    if not line:
                        break
                    if isinstance(line, str):
                        line = line.encode("utf-8")
                    if not line:
                        continue
                    chunk = ("%X\r\n" % len(line)).encode("ascii")
                    self.wfile.write(chunk + line + b"\r\n")
                    self.wfile.flush()
                self.wfile.write(b"0\r\n\r\n")
                self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError, OSError):
                return
        else:
            body = response.read()
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            self.wfile.flush()

    def _send_upstream_error(self, exc, body):
        self.send_response(exc.code)
        for key, value in exc.headers.items():
            lower = key.lower()
            if lower in self.hop_by_hop or lower in ("content-length",):
                continue
            self.send_header(key, value)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        self.wfile.flush()

    def _send_json(self, status, payload):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        self.wfile.flush()


def main():
    listen_host = str(config.get("listen", "127.0.0.1"))
    listen_port = int(config.get("port", 8085) or 8085)
    server = ThreadedHTTPServer((listen_host, listen_port), BridgeRequestHandler)
    print(
        f"OpenRouter Bridge running on http://{listen_host}:{listen_port}",
        flush=True,
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
