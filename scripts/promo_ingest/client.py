"""Polite HTTP transport: robots.txt, rate limits, retries, and conditional GET.

No IP rotation, browser impersonation, CAPTCHA solving, or logins are supported.
"""

from __future__ import annotations

import ipaddress
import re
import socket
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from typing import Any, Protocol

from .errors import IngestError

_USER_AGENT_PREFIX = "PromoMapIngest/1.0"
_EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
_URL_CONTACT = re.compile(r"^https?://[^\s]+$")
_MIN_INTERVAL = 3.0
_MAX_ATTEMPTS = 3
_MAX_BYTES = 8_000_000


@dataclass
class Response:
    url: str
    status: int
    headers: dict[str, str]
    body: bytes

    @property
    def text(self) -> str:
        return self.body.decode("utf-8", errors="replace")

    @property
    def etag(self) -> str | None:
        return self.headers.get("etag")

    @property
    def last_modified(self) -> str | None:
        return self.headers.get("last-modified")


class Transport(Protocol):
    """Injectable HTTP boundary used by every source, including adapters."""

    def request(
        self,
        method: str,
        url: str,
        headers: dict[str, str],
        body: bytes | None = None,
    ) -> Response:
        ...


def validate_public_https_url(url: str) -> str:
    """Ensure remote ingestion requests only target public HTTPS endpoints."""
    parts = urllib.parse.urlsplit(url)
    if parts.scheme.lower() != "https":
        raise IngestError("INGEST-400", "Only HTTPS source URLs are permitted.")
    if parts.username or parts.password or not parts.hostname:
        raise IngestError("INGEST-400", "Source URL must not embed credentials.")
    host = parts.hostname.strip().lower().rstrip(".")
    if host in {"localhost", "ip6-localhost"} or host.endswith(
        (".localhost", ".local", ".internal", ".home.arpa", ".arpa")
    ):
        raise IngestError("INGEST-403", "Refused local or internal hostname.")
    try:
        ip = ipaddress.ip_address(host)
    except ValueError:
        ip = None
    if ip is not None:
        if (
            ip.is_private
            or ip.is_loopback
            or ip.is_link_local
            or ip.is_multicast
            or ip.is_reserved
            or ip.is_unspecified
        ):
            raise IngestError("INGEST-403", "Refused non-public IP literal.")
    else:
        try:
            infos = socket.getaddrinfo(host, parts.port or 443, type=socket.SOCK_STREAM)
        except OSError:
            infos = []
        for _, _, _, _, sockaddr in infos:
            addr_text = sockaddr[0].split("%", 1)[0]
            try:
                resolved = ipaddress.ip_address(addr_text)
            except ValueError:
                continue
            if (
                resolved.is_private
                or resolved.is_loopback
                or resolved.is_link_local
                or resolved.is_multicast
                or resolved.is_reserved
                or resolved.is_unspecified
            ):
                raise IngestError(
                    "INGEST-403", "Refused hostname resolving to private/local IP."
                )
    return url


class _SafeRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        resolved = urllib.parse.urljoin(req.full_url, newurl)
        validate_public_https_url(resolved)
        return super().redirect_request(req, fp, code, msg, headers, resolved)


class UrllibTransport:
    """Standard-library HTTPS transport with bounded response size and SSRF protection."""

    _opener = urllib.request.build_opener(_SafeRedirectHandler())

    def request(
        self,
        method: str,
        url: str,
        headers: dict[str, str],
        body: bytes | None = None,
    ) -> Response:
        validate_public_https_url(url)
        request = urllib.request.Request(url, data=body, headers=headers, method=method)
        try:
            with self._opener.open(request, timeout=25) as response:
                validate_public_https_url(response.geturl())
                data = response.read(_MAX_BYTES + 1)
                if len(data) > _MAX_BYTES:
                    raise IngestError("INGEST-413", "Source response is too large.")
                return Response(
                    url=response.geturl(),
                    status=response.status,
                    headers={k.lower(): v for k, v in response.headers.items()},
                    body=data,
                )
        except urllib.error.HTTPError as error:
            return Response(
                url=url,
                status=error.code,
                headers={k.lower(): v for k, v in error.headers.items()},
                body=error.read(_MAX_BYTES) or b"",
            )
        except IngestError:
            raise
        except (OSError, TimeoutError) as error:
            raise IngestError("INGEST-502", f"Request failed: {error}", retryable=True) from error


def user_agent_from_config(value: str | None) -> str:
    """Build a User-Agent with a real contact URL or email, or refuse to start."""
    contact = (value or "").strip()
    if not (_EMAIL.fullmatch(contact) or _URL_CONTACT.fullmatch(contact)):
        raise IngestError(
            "INGEST-400",
            "Configure user_agent_contact with a contact email or HTTPS URL.",
        )
    return f"{_USER_AGENT_PREFIX} (+{contact})"


@dataclass
class _Robots:
    allowed: dict[str, bool] = field(default_factory=dict)
    delays: dict[str, float] = field(default_factory=dict)
    fetched: set[str] = field(default_factory=set)
    rules: dict[str, list[tuple[str, bool]]] = field(default_factory=dict)


@dataclass
class _HostState:
    last_request: float = 0.0
    next_allowed: float = 0.0
    etags: dict[str, str] = field(default_factory=dict)
    last_modified: dict[str, str] = field(default_factory=dict)
    lock: threading.RLock = field(default_factory=threading.RLock)


class PoliteClient:
    """Shared client used by sources and adapters."""

    def __init__(
        self,
        transport: Transport | None = None,
        *,
        user_agent: str,
        now=time.monotonic,
        sleep=time.sleep,
        min_interval: float = _MIN_INTERVAL,
    ) -> None:
        contact = user_agent
        if " (" in user_agent:
            contact = user_agent.rsplit(" (", 1)[-1].rstrip(")")
        contact = contact.removeprefix("+")
        if contact.startswith("mailto:"):
            contact = contact[len("mailto:"):]
        if not (_EMAIL.fullmatch(contact) or _URL_CONTACT.fullmatch(contact)):
            raise IngestError(
                "INGEST-400",
                "User-Agent must contain a contact email or URL.",
            )
        self.transport = transport or UrllibTransport()
        self.user_agent = user_agent
        self.now = now
        self.sleep = sleep
        self.min_interval = max(min_interval, _MIN_INTERVAL)
        self.hosts: dict[str, _HostState] = {}
        self.robots = _Robots()
        self._state_lock = threading.RLock()

    def host_for(self, url: str) -> str:
        parsed = urllib.parse.urlsplit(url)
        if parsed.scheme != "https" or not parsed.hostname:
            raise IngestError("INGEST-400", "Sources must use HTTPS URLs.")
        if parsed.username or parsed.password:
            raise IngestError("INGEST-400", "Source URLs must not contain credentials.")
        return f"{parsed.hostname}:{parsed.port or 443}"

    def _host_state(self, host: str) -> _HostState:
        with self._state_lock:
            return self.hosts.setdefault(host, _HostState())

    def _wait(self, host: str, delay: float = 0.0) -> None:
        state = self._host_state(host)
        earliest = max(
            state.last_request + self.min_interval,
            state.next_allowed,
            self.now() + delay,
        )
        wait = earliest - self.now()
        if wait > 0:
            self.sleep(wait)
        state.last_request = self.now()

    @staticmethod
    def _retry_after(headers: dict[str, str]) -> float:
        value = headers.get("retry-after")
        if value is None:
            return 0.0
        try:
            return max(0.0, float(value))
        except ValueError:
            try:
                when = parsedate_to_datetime(value)
                if when.tzinfo is None:
                    when = when.replace(tzinfo=timezone.utc)
                return max(0.0, (when - datetime.now(timezone.utc)).total_seconds())
            except (TypeError, ValueError):
                return 0.0

    def _raw(self, method: str, url: str, headers: dict[str, str], body: bytes | None) -> Response:
        merged = {
            "User-Agent": self.user_agent,
            "Accept": "application/json, text/html;q=0.9, */*;q=0.5",
        }
        merged.update(headers)
        api_key = getattr(self, "anthropic_api_key", None)
        if api_key and url.startswith("https://api.anthropic.com/"):
            merged.update(
                {
                    "x-api-key": api_key,
                    "anthropic-version": "2023-06-01",
                    "Content-Type": "application/json; charset=utf-8",
                }
            )
        rest_headers = getattr(self, "rest_headers", None)
        if rest_headers and "/rest/v1/" in url:
            merged.update(rest_headers)
        return self.transport.request(method, url, merged, body)

    def _robots_for(self, host: str) -> None:
        if host in self.robots.fetched:
            return
        self.robots.fetched.add(host)
        url = f"https://{host}/robots.txt"
        self._wait(host)
        response = self._raw("GET", url, {}, None)
        if response.status == 404:
            # Missing robots.txt means allowed.
            self.robots.allowed[host] = True
            return
        if response.status in (401, 403) or response.status >= 500:
            self.robots.allowed[host] = False
            return
        if response.status != 200:
            self.robots.allowed[host] = False
            return

        rules: list[tuple[str, bool]] = []
        delay = 0.0
        agent = _USER_AGENT_PREFIX.lower()
        active: list[str] = []
        for raw in response.text.splitlines():
            line = raw.split("#", 1)[0].strip()
            if not line or ":" not in line:
                continue
            key, value = (part.strip() for part in line.split(":", 1))
            lower = key.lower()
            if lower == "user-agent":
                token = value.lower()
                active = [token] if token == "*" or token in agent else []
            elif lower == "disallow" and active:
                rules.append((value.strip(), False))
            elif lower == "allow" and active:
                rules.append((value.strip(), True))
            elif lower == "crawl-delay" and active:
                try:
                    delay = max(delay, float(value))
                except ValueError:
                    pass
        self.robots.rules[host] = rules
        self.robots.delays[host] = delay
        self.robots.allowed[host] = True

    def allowed(self, url: str) -> bool:
        """Fetch and obey robots.txt; missing robots.txt means allowed."""
        try:
            host = self.host_for(url)
        except IngestError:
            return False
        self._robots_for(host)
        if not self.robots.allowed.get(host, False):
            return False
        parsed = urllib.parse.urlsplit(url)
        path = parsed.path or "/"
        if parsed.query:
            path += "?" + parsed.query
        matched = (0, True)
        for prefix, is_allowed in self.robots.rules.get(host, []):
            if prefix and path.startswith(prefix) and len(prefix) > matched[0]:
                matched = (len(prefix), is_allowed)
        return matched[1]

    def get(
        self,
        url: str,
        *,
        accept: str | None = None,
        use_etag: bool = True,
    ) -> Response | None:
        """GET one URL with robots/rate-limit/ETag/Last-Modified handling; None means 304."""
        host = self.host_for(url)
        state = self._host_state(host)
        with state.lock:
            if not self.allowed(url):
                raise IngestError("INGEST-403", f"robots.txt disallows {url}")
            headers = {"Accept": accept} if accept else {}
            if use_etag:
                if url in state.etags:
                    headers["If-None-Match"] = state.etags[url]
                if url in state.last_modified:
                    headers["If-Modified-Since"] = state.last_modified[url]

            for attempt in range(1, _MAX_ATTEMPTS + 1):
                self._wait(host, self.robots.delays.get(host, 0.0))
                response = self._raw("GET", url, headers, None)
                if response.status == 304:
                    return None
                if response.status in (301, 302, 303, 307, 308):
                    location = response.headers.get("location")
                    if location is None:
                        raise IngestError("INGEST-502", "Redirect without Location header.")
                    redirected = urllib.parse.urljoin(response.url or url, location)
                    redirect_host = self.host_for(redirected)
                    if not self.allowed(redirected):
                        raise IngestError("INGEST-403", "Redirected URL disallowed by robots.txt.")
                    url, host = redirected, redirect_host
                    state = self._host_state(host)
                    continue
                if response.status in (429, 503):
                    delay = self._retry_after(response.headers)
                    if delay <= 0:
                        delay = float(2 ** (attempt - 1)) * self.min_interval
                    if attempt == _MAX_ATTEMPTS:
                        raise IngestError(
                            "INGEST-429", f"Rate limited by {host} after {attempt} attempts."
                        )
                    self.sleep(delay)
                    state.next_allowed = self.now() + delay
                    continue
                if response.status >= 500 and attempt < _MAX_ATTEMPTS:
                    delay = float(2 ** (attempt - 1)) * self.min_interval
                    self.sleep(delay)
                    state.next_allowed = self.now() + delay
                    continue
                if response.status >= 400:
                    raise IngestError("INGEST-502", f"Source returned HTTP {response.status}.")
                if response.etag:
                    state.etags[url] = response.etag
                if response.last_modified:
                    state.last_modified[url] = response.last_modified
                return response
            return None

    def post_json(self, url: str, payload: dict[str, Any], *, trusted: bool = False) -> Response:
        """POST JSON. Retailer requests obey robots; trusted APIs use only rate limits."""
        import json

        host = self.host_for(url)
        state = self._host_state(host)
        with state.lock:
            if not trusted and not self.allowed(url):
                raise IngestError("INGEST-403", f"robots.txt disallows {url}")
            body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
            self._wait(host, 0.0 if trusted else self.robots.delays.get(host, 0.0))
            response = self._raw(
                "POST", url, {"Content-Type": "application/json; charset=utf-8"}, body
            )
            if response.status >= 400:
                raise IngestError("INGEST-502", f"Source returned HTTP {response.status}.")
            return response
