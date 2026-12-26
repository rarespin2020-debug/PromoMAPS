"""Flyer-PDF promotion ingestion with an injectable vision-model adapter.

The worker owns persistence and validation; ``VisionModel`` is the boundary for
the provider-specific call that sends the PDF to a vision-capable language
model and returns structured promotion candidates.

Each candidate must include a title and a confidence score from 0 to 1.
Optional text fields are description, product, discount, valid_from,
valid_to, and terms; dates use YYYY-MM-DD. Review candidates may also include
``page_image_data`` as an image data URI and ``page_number`` for the source
page preview.

Default promotions columns: id, run_id, source_url, title, description,
product, discount, valid_from, valid_to, terms, latitude, longitude,
confidence, created_at.
"""

from __future__ import annotations

import ipaddress
import http.client
import json
import logging
import math
import socket
import ssl
import sqlite3
import time
import uuid
from collections.abc import Callable, Mapping, Sequence
from contextlib import closing
from dataclasses import dataclass
from datetime import date, datetime, timezone
from typing import Protocol
from urllib.parse import urlsplit


_PROMOTION_FIELDS = (
    "title",
    "description",
    "product",
    "discount",
    "valid_from",
    "valid_to",
    "terms",
)
_LOCATION_FIELDS = ("latitude", "longitude")
_MATCH_TEXT_FIELDS = ("title", "description", "product", "discount", "terms")
_TEXT_LIMITS = {
    "title": 300,
    "description": 4000,
    "product": 1000,
    "discount": 500,
    "valid_from": 10,
    "valid_to": 10,
    "terms": 4000,
}
ERROR_FETCH = "INGEST-001"
ERROR_MODEL = "INGEST-002"
ERROR_MODEL_OUTPUT = "INGEST-003"
ERROR_PERSISTENCE = "INGEST-004"
ERROR_RETRY = "INGEST-005"
ERROR_UNKNOWN = "INGEST-999"
ERROR_PUSH_DELIVERY = "WATCH-001"
ERROR_NOTIFICATION_DISPATCH = "WATCH-002"
ERROR_DAILY_PUSH_LIMIT = "WATCH-003"
ERROR_WATCHLIST_INPUT = "WATCH-004"
ERROR_WATCHLIST_PERSISTENCE = "WATCH-005"
_LOGGER = logging.getLogger(__name__)


class PushSender(Protocol):
    """Adapter that sends one push payload to a registered device token."""

    def __call__(self, push_token: str, payload: Mapping[str, str]) -> None:
        """Send a push notification."""
        ...


class VisionModel(Protocol):
    """Provider adapter that extracts structured candidates from a PDF."""

    def extract_promotions(
        self, pdf_bytes: bytes, source_url: str
    ) -> Sequence[Mapping[str, object]]:
        """Return candidates with the fields documented by the worker."""
        ...


@dataclass(frozen=True)
class IngestionResult:
    run_id: str
    attempts: int
    promotions_created: int
    review_items_created: int


class IngestionRunError(RuntimeError):
    """Raised when ingestion fails after its configured retry attempts."""

    def __init__(
        self, run_id: str, attempts: int, code: str, message: str
    ) -> None:
        super().__init__(
            f"[{code}] Ingestion run {run_id} failed after {attempts} attempt(s): {message}"
        )
        self.run_id = run_id
        self.attempts = attempts
        self.code = code


class WatchlistDispatchError(RuntimeError):
    """Raised when notification records cannot be safely claimed or updated."""

    code = ERROR_NOTIFICATION_DISPATCH


class WatchlistInputError(ValueError):
    """Raised when a watchlist registration contains invalid values."""

    code = ERROR_WATCHLIST_INPUT

    def __init__(self, message: str) -> None:
        super().__init__(f"[{self.code}] {message}")


class WatchlistPersistenceError(RuntimeError):
    """Raised when a user's watchlist cannot be persisted."""

    code = ERROR_WATCHLIST_PERSISTENCE

    def __init__(self, message: str) -> None:
        super().__init__(f"[{self.code}] {message}")


class IngestionFailure(RuntimeError):
    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code


def _utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _validate_public_http_url(url: str) -> str:
    parsed = urlsplit(url)
    if (
        parsed.scheme not in {"http", "https"}
        or not parsed.hostname
        or parsed.username is not None
        or parsed.password is not None
    ):
        raise ValueError("Flyer URL must be an HTTP(S) URL without embedded credentials")

    try:
        port = parsed.port or (443 if parsed.scheme == "https" else 80)
        addresses = socket.getaddrinfo(
            parsed.hostname, port, type=socket.SOCK_STREAM
        )
    except (OSError, ValueError) as exc:
        raise ValueError(f"Unable to resolve flyer host: {exc}") from exc

    if not addresses:
        raise ValueError("Flyer host did not resolve to an address")
    public_addresses: set[str] = set()
    for address in {entry[4][0] for entry in addresses}:
        try:
            ip = ipaddress.ip_address(address.split("%", 1)[0])
        except ValueError as exc:
            raise ValueError("Flyer host resolved to an invalid IP address") from exc
        if not ip.is_global:
            raise ValueError("Flyer URL must resolve only to public IP addresses")
        public_addresses.add(address)
    return sorted(public_addresses)[0]


def fetch_pdf(
    url: str, *, timeout: float = 20.0, max_bytes: int = 25_000_000
) -> bytes:
    """Fetch a public PDF, rejecting redirects and oversized/non-PDF responses."""
    if timeout <= 0:
        raise ValueError("timeout must be positive")
    if max_bytes < 1:
        raise ValueError("max_bytes must be positive")
    parsed = urlsplit(url)
    hostname = parsed.hostname
    assert hostname is not None
    port = parsed.port or (443 if parsed.scheme == "https" else 80)
    public_ip = _validate_public_http_url(url)
    raw_socket: socket.socket | None = None
    connection: http.client.HTTPConnection | None = None
    try:
        raw_socket = socket.create_connection((public_ip, port), timeout=timeout)
        if parsed.scheme == "https":
            raw_socket = ssl.create_default_context().wrap_socket(
                raw_socket, server_hostname=hostname
            )
        connection = http.client.HTTPConnection(hostname, port, timeout=timeout)
        connection.sock = raw_socket
        raw_socket = None
        request_target = parsed.path or "/"
        if parsed.query:
            request_target += f"?{parsed.query}"
        connection.request(
            "GET", request_target, headers={"Accept": "application/pdf"}
        )
        response = connection.getresponse()
        if response.status != 200:
            raise RuntimeError(
                f"Flyer server returned HTTP status {response.status}"
            )
        pdf_bytes = response.read(max_bytes + 1)
    except (http.client.HTTPException, ssl.SSLError, TimeoutError, OSError) as exc:
        raise RuntimeError(f"Could not fetch flyer PDF: {exc}") from exc
    finally:
        if connection is not None:
            connection.close()
        elif raw_socket is not None:
            raw_socket.close()

    if len(pdf_bytes) > max_bytes:
        raise ValueError(f"Flyer PDF exceeds the {max_bytes}-byte limit")
    if not pdf_bytes.startswith(b"%PDF-"):
        raise ValueError("URL response is not a PDF")
    return pdf_bytes


def _confidence(candidate: Mapping[str, object]) -> float | None:
    raw = candidate.get("confidence")
    if isinstance(raw, bool) or not isinstance(raw, (int, float)):
        return None
    try:
        value = float(raw)
    except OverflowError:
        return None
    if not math.isfinite(value) or not 0 <= value <= 1:
        return None
    return value


def _validate_candidate(
    candidate: Mapping[str, object], min_confidence: float
) -> tuple[dict[str, object], list[str]]:
    errors: list[str] = []
    normalized: dict[str, object] = {}

    for field in _PROMOTION_FIELDS:
        value = candidate.get(field)
        if value is None:
            if field == "title":
                errors.append("title is required")
            normalized[field] = None
            continue
        if not isinstance(value, str):
            errors.append(f"{field} must be a string")
            normalized[field] = None
            continue
        value = value.strip()
        if field == "title" and not value:
            errors.append("title is required")
        if len(value) > _TEXT_LIMITS[field]:
            errors.append(f"{field} exceeds {_TEXT_LIMITS[field]} characters")
        if field in {"valid_from", "valid_to"} and value:
            try:
                parsed_date = date.fromisoformat(value)
            except ValueError:
                errors.append(f"{field} must be an ISO date (YYYY-MM-DD)")
            else:
                if parsed_date.isoformat() != value:
                    errors.append(f"{field} must be an ISO date (YYYY-MM-DD)")
        normalized[field] = value or None

    for field in _LOCATION_FIELDS:
        value = candidate.get(field)
        if value is None or value == "":
            normalized[field] = None
            continue
        if isinstance(value, bool) or not isinstance(value, (int, float)):
            errors.append(f"{field} must be a finite number")
            normalized[field] = None
            continue
        try:
            numeric_value = float(value)
        except OverflowError:
            errors.append(f"{field} must be a finite number")
            normalized[field] = None
            continue
        limit = 90 if field == "latitude" else 180
        if not math.isfinite(numeric_value) or not -limit <= numeric_value <= limit:
            errors.append(f"{field} must be between {-limit} and {limit}")
            normalized[field] = None
            continue
        normalized[field] = numeric_value

    if (normalized["latitude"] is None) != (normalized["longitude"] is None):
        errors.append("latitude and longitude must both be provided")

    start = normalized["valid_from"]
    end = normalized["valid_to"]
    if isinstance(start, str) and isinstance(end, str):
        if start and end and start > end:
            errors.append("valid_from must not be after valid_to")

    confidence = _confidence(candidate)
    if confidence is None:
        errors.append("confidence must be a number from 0 to 1")
    elif confidence < min_confidence:
        errors.append(f"confidence {confidence:.3f} is below {min_confidence:.3f}")
    normalized["confidence"] = confidence
    return normalized, errors


def _distance_km(
    latitude_a: float, longitude_a: float, latitude_b: float, longitude_b: float
) -> float:
    """Return the great-circle distance between two points in kilometers."""
    earth_radius_km = 6371.0088
    lat_a = math.radians(latitude_a)
    lat_b = math.radians(latitude_b)
    lat_delta = lat_b - lat_a
    lon_delta = math.radians(longitude_b - longitude_a)
    haversine = (
        math.sin(lat_delta / 2) ** 2
        + math.cos(lat_a) * math.cos(lat_b) * math.sin(lon_delta / 2) ** 2
    )
    return 2 * earth_radius_km * math.asin(math.sqrt(min(1.0, haversine)))


def _matching_watchlist_users(
    connection: sqlite3.Connection, promotion: Mapping[str, object]
) -> list[tuple[str, str]]:
    latitude = promotion.get("latitude")
    longitude = promotion.get("longitude")
    if not isinstance(latitude, (int, float)) or not isinstance(
        longitude, (int, float)
    ):
        return []

    promotion_text = [
        value.casefold()
        for field in _MATCH_TEXT_FIELDS
        if isinstance((value := promotion.get(field)), str) and value
    ]
    if not promotion_text:
        return []

    matches: dict[str, str] = {}
    rows = connection.execute(
        """
        SELECT u.user_id, u.latitude, u.longitude, u.radius_km, u.push_token,
               w.watchword
        FROM watchlist_users AS u
        JOIN user_watchwords AS w ON w.user_id = u.user_id
        ORDER BY u.user_id, w.watchword
        """
    )
    for row in rows:
        if row["user_id"] in matches:
            continue
        if not any(row["watchword"] in text for text in promotion_text):
            continue
        if (
            _distance_km(
                float(latitude),
                float(longitude),
                row["latitude"],
                row["longitude"],
            )
            <= row["radius_km"]
        ):
            matches[row["user_id"]] = row["push_token"]
    return sorted(matches.items())


def _queue_promotion_notifications(
    connection: sqlite3.Connection,
    promotion_id: str,
    promotion: Mapping[str, object],
    created_at: str,
) -> None:
    notification_date = datetime.fromisoformat(created_at).date().isoformat()
    for user_id, _ in _matching_watchlist_users(connection, promotion):
        connection.execute(
            """
            INSERT OR IGNORE INTO push_notifications (
                id, promotion_id, user_id, notification_date, status, created_at
            ) VALUES (?, ?, ?, ?, 'queued', ?)
            """,
            (
                str(uuid.uuid4()),
                promotion_id,
                user_id,
                notification_date,
                created_at,
            ),
        )


def _validate_watchlist_number(
    value: object, field: str, minimum: float, maximum: float | None = None
) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValueError(f"{field} must be a finite number")
    try:
        normalized = float(value)
    except OverflowError as exc:
        raise ValueError(f"{field} must be a finite number") from exc
    if not math.isfinite(normalized) or normalized < minimum:
        raise ValueError(f"{field} must be a finite number at least {minimum}")
    if maximum is not None and normalized > maximum:
        raise ValueError(f"{field} must be at most {maximum}")
    return normalized


def register_watchlist_user(
    database_path: str,
    user_id: str,
    watchwords: Sequence[str],
    latitude: float,
    longitude: float,
    radius_km: float,
    push_token: str,
) -> None:
    """Create or replace a user's location, radius, token, and watchwords."""
    if not isinstance(user_id, str) or not user_id.strip() or len(user_id) > 200:
        raise WatchlistInputError("user_id must be 1-200 characters")
    if isinstance(watchwords, (str, bytes)) or not isinstance(watchwords, Sequence):
        raise WatchlistInputError("watchwords must be a sequence of non-empty strings")
    normalized_watchwords: list[str] = []
    seen_watchwords: set[str] = set()
    for watchword in watchwords:
        if not isinstance(watchword, str) or not watchword.strip():
            raise WatchlistInputError("watchwords must contain only non-empty strings")
        normalized = watchword.strip().casefold()
        if normalized not in seen_watchwords:
            normalized_watchwords.append(normalized)
            seen_watchwords.add(normalized)
    if not normalized_watchwords:
        raise WatchlistInputError("at least one watchword is required")
    try:
        normalized_latitude = _validate_watchlist_number(
            latitude, "latitude", -90, 90
        )
        normalized_longitude = _validate_watchlist_number(
            longitude, "longitude", -180, 180
        )
        normalized_radius = _validate_watchlist_number(radius_km, "radius_km", 0)
    except ValueError as exc:
        raise WatchlistInputError(str(exc)) from exc
    if not isinstance(push_token, str) or not push_token.strip():
        raise WatchlistInputError("push_token must be a non-empty string")

    try:
        connection = sqlite3.connect(database_path, timeout=30)
    except sqlite3.Error as exc:
        raise WatchlistPersistenceError(str(exc)) from exc
    try:
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA foreign_keys = ON")
        FlyerIngestionWorker._initialize_schema(connection)
        with connection:
            connection.execute(
                """
                INSERT INTO watchlist_users
                    (user_id, latitude, longitude, radius_km, push_token)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(user_id) DO UPDATE SET
                    latitude = excluded.latitude,
                    longitude = excluded.longitude,
                    radius_km = excluded.radius_km,
                    push_token = excluded.push_token
                """,
                (
                    user_id.strip(),
                    normalized_latitude,
                    normalized_longitude,
                    normalized_radius,
                    push_token.strip(),
                ),
            )
            connection.execute(
                "DELETE FROM user_watchwords WHERE user_id = ?", (user_id.strip(),)
            )
            connection.executemany(
                "INSERT INTO user_watchwords (user_id, watchword) VALUES (?, ?)",
                [(user_id.strip(), word) for word in normalized_watchwords],
            )
    except sqlite3.Error as exc:
        raise WatchlistPersistenceError(str(exc)) from exc
    finally:
        connection.close()


def dispatch_pending_notifications(
    database_path: str, sender: PushSender | None
) -> int:
    """Attempt each queued push once, persisting success or stable failure code."""
    if sender is None:
        return 0

    connection: sqlite3.Connection | None = None
    try:
        connection = sqlite3.connect(database_path, timeout=30)
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA foreign_keys = ON")
        FlyerIngestionWorker._initialize_schema(connection)
        connection.commit()
        connection.execute("BEGIN IMMEDIATE")
        attempted_at = _utc_now()
        attempted_date = attempted_at[:10]
        queued = connection.execute(
            """
            SELECT n.id, n.promotion_id, n.user_id, u.push_token, p.title
            FROM push_notifications AS n
            JOIN watchlist_users AS u ON u.user_id = n.user_id
            JOIN promotions AS p ON p.id = n.promotion_id
            WHERE n.status = 'queued'
            ORDER BY n.created_at, n.id
            """
        ).fetchall()
        claimed_users: set[str] = set()
        claimed: list[sqlite3.Row] = []
        for row in queued:
            if row["user_id"] in claimed_users:
                connection.execute(
                    """
                    UPDATE push_notifications
                    SET status = 'failed', error_code = ?, error = ?
                    WHERE id = ? AND status = 'queued'
                    """,
                    (
                        ERROR_DAILY_PUSH_LIMIT,
                        "A push was already claimed for this user today",
                        row["id"],
                    ),
                )
                continue
            sent_today = connection.execute(
                """
                SELECT 1 FROM push_notifications
                WHERE user_id = ? AND status IN ('sending', 'sent', 'failed')
                  AND substr(attempted_at, 1, 10) = ?
                LIMIT 1
                """,
                (row["user_id"], attempted_date),
            ).fetchone()
            if sent_today is not None:
                connection.execute(
                    """
                    UPDATE push_notifications
                    SET status = 'failed', error_code = ?, error = ?
                    WHERE id = ? AND status = 'queued'
                    """,
                    (
                        ERROR_DAILY_PUSH_LIMIT,
                        "A push was already claimed for this user today",
                        row["id"],
                    ),
                )
                continue
            connection.execute(
                """
                UPDATE push_notifications
                SET status = 'sending', attempted_at = ?
                WHERE id = ? AND status = 'queued'
                """,
                (attempted_at, row["id"]),
            )
            claimed_users.add(row["user_id"])
            claimed.append(row)
        connection.commit()

        sent = 0
        for row in claimed:
            payload = {
                "notification_id": row["id"],
                "promotion_id": row["promotion_id"],
                "title": row["title"],
            }
            try:
                sender(row["push_token"], payload)
            except Exception as exc:
                _LOGGER.exception(
                    "[%s] Push delivery failed for notification %s",
                    ERROR_PUSH_DELIVERY,
                    row["id"],
                )
                with connection:
                    connection.execute(
                        """
                        UPDATE push_notifications
                        SET status = 'failed', error_code = ?, error = ?
                        WHERE id = ? AND status = 'sending'
                        """,
                        (ERROR_PUSH_DELIVERY, str(exc), row["id"]),
                    )
            else:
                with connection:
                    connection.execute(
                        """
                        UPDATE push_notifications
                        SET status = 'sent', sent_at = ?
                        WHERE id = ? AND status = 'sending'
                        """,
                        (_utc_now(), row["id"]),
                    )
                sent += 1
        return sent
    except sqlite3.Error as exc:
        raise WatchlistDispatchError(
            f"[{ERROR_NOTIFICATION_DISPATCH}] Could not dispatch watchlist notifications: {exc}"
        ) from exc
    finally:
        if connection is not None:
            connection.close()


class FlyerIngestionWorker:
    """Fetch, extract, validate, and persist promotions from flyer PDFs."""

    def __init__(
        self,
        database_path: str,
        model: VisionModel,
        *,
        max_attempts: int = 3,
        retry_delay_seconds: float = 1.0,
        min_confidence: float = 0.75,
        pdf_fetcher: Callable[[str], bytes] = fetch_pdf,
        sleeper: Callable[[float], None] = time.sleep,
        push_sender: PushSender | None = None,
    ) -> None:
        if max_attempts < 1:
            raise ValueError("max_attempts must be at least 1")
        if retry_delay_seconds < 0:
            raise ValueError("retry_delay_seconds cannot be negative")
        if not 0 <= min_confidence <= 1:
            raise ValueError("min_confidence must be between 0 and 1")

        self.database_path = database_path
        self.model = model
        self.max_attempts = max_attempts
        self.retry_delay_seconds = retry_delay_seconds
        self.min_confidence = min_confidence
        self.pdf_fetcher = pdf_fetcher
        self.sleeper = sleeper
        self.push_sender = push_sender

    def _connect(self) -> sqlite3.Connection:
        connection = sqlite3.connect(self.database_path, timeout=30)
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA foreign_keys = ON")
        return connection

    @staticmethod
    def _initialize_schema(connection: sqlite3.Connection) -> None:
        connection.executescript(
            """
            CREATE TABLE IF NOT EXISTS ingestion_runs (
                id TEXT PRIMARY KEY,
                source_url TEXT NOT NULL,
                status TEXT NOT NULL CHECK (status IN ('running', 'succeeded', 'failed')),
                started_at TEXT NOT NULL,
                completed_at TEXT,
                attempts INTEGER NOT NULL DEFAULT 0,
                promotions_created INTEGER NOT NULL DEFAULT 0,
                review_items_created INTEGER NOT NULL DEFAULT 0,
                error_code TEXT,
                error TEXT
            );
            CREATE TABLE IF NOT EXISTS ingestion_run_attempts (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                run_id TEXT NOT NULL REFERENCES ingestion_runs(id),
                attempt_number INTEGER NOT NULL,
                started_at TEXT NOT NULL,
                completed_at TEXT NOT NULL,
                succeeded INTEGER NOT NULL CHECK (succeeded IN (0, 1)),
                error_code TEXT,
                error TEXT
            );
            CREATE TABLE IF NOT EXISTS promotions (
                id TEXT PRIMARY KEY,
                run_id TEXT NOT NULL REFERENCES ingestion_runs(id),
                source_url TEXT NOT NULL,
                title TEXT NOT NULL,
                description TEXT,
                product TEXT,
                discount TEXT,
                valid_from TEXT,
                valid_to TEXT,
                terms TEXT,
                latitude REAL,
                longitude REAL,
                confidence REAL NOT NULL CHECK (confidence BETWEEN 0 AND 1),
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS promotion_review_queue (
                id TEXT PRIMARY KEY,
                run_id TEXT NOT NULL REFERENCES ingestion_runs(id),
                source_url TEXT NOT NULL,
                candidate_json TEXT NOT NULL,
                validation_errors TEXT NOT NULL,
                confidence REAL,
                promotion_id TEXT REFERENCES promotions(id),
                status TEXT NOT NULL DEFAULT 'pending'
                    CHECK (status IN ('pending', 'approved', 'rejected')),
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS user_reports (
                id TEXT PRIMARY KEY,
                review_item_id TEXT REFERENCES promotion_review_queue(id),
                promotion_id TEXT REFERENCES promotions(id),
                reporter TEXT NOT NULL,
                report_text TEXT NOT NULL,
                created_at TEXT NOT NULL,
                CHECK (review_item_id IS NOT NULL OR promotion_id IS NOT NULL)
            );
            CREATE TABLE IF NOT EXISTS watchlist_users (
                user_id TEXT PRIMARY KEY,
                latitude REAL NOT NULL CHECK (latitude BETWEEN -90 AND 90),
                longitude REAL NOT NULL CHECK (longitude BETWEEN -180 AND 180),
                radius_km REAL NOT NULL CHECK (radius_km >= 0),
                push_token TEXT NOT NULL CHECK (length(trim(push_token)) > 0)
            );
            CREATE TABLE IF NOT EXISTS user_watchwords (
                user_id TEXT NOT NULL REFERENCES watchlist_users(user_id)
                    ON DELETE CASCADE,
                watchword TEXT NOT NULL CHECK (length(trim(watchword)) > 0),
                PRIMARY KEY (user_id, watchword)
            );
            CREATE TABLE IF NOT EXISTS push_notifications (
                id TEXT PRIMARY KEY,
                promotion_id TEXT NOT NULL REFERENCES promotions(id),
                user_id TEXT NOT NULL REFERENCES watchlist_users(user_id),
                notification_date TEXT NOT NULL,
                status TEXT NOT NULL CHECK (
                    status IN ('queued', 'sending', 'sent', 'failed')
                ),
                created_at TEXT NOT NULL,
                attempted_at TEXT,
                sent_at TEXT,
                error_code TEXT,
                error TEXT,
                UNIQUE (user_id, notification_date)
            );
            CREATE INDEX IF NOT EXISTS user_watchwords_lookup
                ON user_watchwords(watchword);
            CREATE TABLE IF NOT EXISTS telemetry_consent (
                anonymous_id TEXT PRIMARY KEY,
                enabled INTEGER NOT NULL CHECK (enabled IN (0, 1)),
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS analytics_events (
                id TEXT PRIMARY KEY,
                anonymous_id TEXT NOT NULL REFERENCES telemetry_consent(anonymous_id)
                    ON DELETE CASCADE,
                event_name TEXT NOT NULL CHECK (
                    event_name IN ('map_open', 'filter_use', 'promotion_view', 'navigate_tap')
                ),
                occurred_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS analytics_events_by_time
                ON analytics_events(occurred_at);
            CREATE TABLE IF NOT EXISTS crash_reports (
                id TEXT PRIMARY KEY,
                anonymous_id TEXT NOT NULL REFERENCES telemetry_consent(anonymous_id)
                    ON DELETE CASCADE,
                error_code TEXT NOT NULL,
                error_type TEXT NOT NULL,
                app_version TEXT NOT NULL,
                occurred_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS product_feedback (
                id TEXT PRIMARY KEY,
                anonymous_id TEXT NOT NULL REFERENCES telemetry_consent(anonymous_id)
                    ON DELETE CASCADE,
                message TEXT NOT NULL,
                submitted_at TEXT NOT NULL
            );
            """
        )
        notification_columns = {
            row["name"]
            for row in connection.execute("PRAGMA table_info(push_notifications)")
        }
        if "attempted_at" not in notification_columns:
            connection.execute(
                "ALTER TABLE push_notifications ADD COLUMN attempted_at TEXT"
            )
        promotion_columns = {
            row["name"] for row in connection.execute("PRAGMA table_info(promotions)")
        }
        for column in _LOCATION_FIELDS:
            if column not in promotion_columns:
                connection.execute(f"ALTER TABLE promotions ADD COLUMN {column} REAL")
        run_columns = {
            row["name"] for row in connection.execute("PRAGMA table_info(ingestion_runs)")
        }
        if "error_code" not in run_columns:
            connection.execute("ALTER TABLE ingestion_runs ADD COLUMN error_code TEXT")
        attempt_columns = {
            row["name"]
            for row in connection.execute("PRAGMA table_info(ingestion_run_attempts)")
        }
        if "error_code" not in attempt_columns:
            connection.execute(
                "ALTER TABLE ingestion_run_attempts ADD COLUMN error_code TEXT"
            )
        review_columns = {
            row["name"]
            for row in connection.execute(
                "PRAGMA table_info(promotion_review_queue)"
            )
        }
        if "promotion_id" not in review_columns:
            connection.execute(
                "ALTER TABLE promotion_review_queue "
                "ADD COLUMN promotion_id TEXT REFERENCES promotions(id)"
            )

    def _record_failed_attempt(
        self,
        connection: sqlite3.Connection,
        run_id: str,
        attempt: int,
        started_at: str,
        error: Exception,
    ) -> None:
        error_code = getattr(error, "code", ERROR_UNKNOWN)
        completed_at = _utc_now()
        connection.execute(
            """
            INSERT INTO ingestion_run_attempts
                (run_id, attempt_number, started_at, completed_at, succeeded, error_code, error)
            VALUES (?, ?, ?, ?, 0, ?, ?)
            """,
            (run_id, attempt, started_at, completed_at, error_code, str(error)),
        )
        connection.execute(
            "UPDATE ingestion_runs SET attempts = ? WHERE id = ?",
            (attempt, run_id),
        )
        connection.commit()

    def _persist_success(
        self,
        connection: sqlite3.Connection,
        run_id: str,
        source_url: str,
        attempt: int,
        started_at: str,
        promotions: list[dict[str, object]],
        reviews: list[tuple[Mapping[str, object], list[str], float | None]],
    ) -> None:
        completed_at = _utc_now()
        with connection:
            for promotion in promotions:
                promotion_id = str(uuid.uuid4())
                connection.execute(
                    """
                    INSERT INTO promotions (
                        id, run_id, source_url, title, description, product, discount,
                        valid_from, valid_to, terms, latitude, longitude,
                        confidence, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        promotion_id,
                        run_id,
                        source_url,
                        promotion["title"],
                        promotion["description"],
                        promotion["product"],
                        promotion["discount"],
                        promotion["valid_from"],
                        promotion["valid_to"],
                        promotion["terms"],
                        promotion["latitude"],
                        promotion["longitude"],
                        promotion["confidence"],
                        completed_at,
                    ),
                )
                _queue_promotion_notifications(
                    connection, promotion_id, promotion, completed_at
                )
            for candidate, errors, confidence in reviews:
                connection.execute(
                    """
                    INSERT INTO promotion_review_queue (
                        id, run_id, source_url, candidate_json,
                        validation_errors, confidence, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        str(uuid.uuid4()),
                        run_id,
                        source_url,
                        json.dumps(candidate, ensure_ascii=False),
                        json.dumps(errors, ensure_ascii=False),
                        confidence,
                        completed_at,
                    ),
                )
            connection.execute(
                """
                INSERT INTO ingestion_run_attempts
                    (run_id, attempt_number, started_at, completed_at,
                     succeeded, error_code, error)
                VALUES (?, ?, ?, ?, 1, NULL, NULL)
                """,
                (run_id, attempt, started_at, completed_at),
            )
            connection.execute(
                """
                UPDATE ingestion_runs
                SET status = 'succeeded', completed_at = ?, attempts = ?,
                    promotions_created = ?, review_items_created = ?,
                    error_code = NULL, error = NULL
                WHERE id = ?
                """,
                (
                    completed_at,
                    attempt,
                    len(promotions),
                    len(reviews),
                    run_id,
                ),
            )

    def ingest(self, source_url: str) -> IngestionResult:
        """Run ingestion and raise ``IngestionRunError`` after logged failures."""
        run_id = str(uuid.uuid4())
        try:
            connection = self._connect()
        except Exception as exc:
            raise IngestionRunError(
                run_id, 0, ERROR_PERSISTENCE, str(exc)
            ) from exc

        with closing(connection):
            try:
                self._initialize_schema(connection)
                connection.execute(
                    """
                    INSERT INTO ingestion_runs (id, source_url, status, started_at)
                    VALUES (?, ?, 'running', ?)
                    """,
                    (run_id, source_url, _utc_now()),
                )
                connection.commit()
            except Exception as exc:
                raise IngestionRunError(
                    run_id, 0, ERROR_PERSISTENCE, str(exc)
                ) from exc

            last_error: Exception | None = None
            attempts_used = 0
            for attempt in range(1, self.max_attempts + 1):
                attempts_used = attempt
                attempt_started_at = _utc_now()
                try:
                    try:
                        pdf_bytes = self.pdf_fetcher(source_url)
                        if (
                            not isinstance(pdf_bytes, bytes)
                            or not pdf_bytes.startswith(b"%PDF-")
                        ):
                            raise ValueError(
                                "PDF fetcher must return PDF bytes beginning with %PDF-"
                            )
                    except Exception as exc:
                        raise IngestionFailure(ERROR_FETCH, str(exc)) from exc

                    try:
                        candidates = self.model.extract_promotions(
                            pdf_bytes, source_url
                        )
                    except Exception as exc:
                        raise IngestionFailure(ERROR_MODEL, str(exc)) from exc
                    if (
                        not isinstance(candidates, Sequence)
                        or isinstance(candidates, (str, bytes, bytearray))
                    ):
                        raise IngestionFailure(
                            ERROR_MODEL_OUTPUT,
                            "Vision model must return a sequence of promotion objects",
                        )

                    promotions: list[dict[str, object]] = []
                    reviews: list[
                        tuple[Mapping[str, object], list[str], float | None]
                    ] = []
                    for candidate in candidates:
                        if not isinstance(candidate, Mapping):
                            raise IngestionFailure(
                                ERROR_MODEL_OUTPUT,
                                "Vision model returned a non-object promotion candidate",
                            )
                        normalized, errors = _validate_candidate(
                            candidate, self.min_confidence
                        )
                        if errors:
                            reviews.append(
                                (candidate, errors, _confidence(candidate))
                            )
                        else:
                            promotions.append(normalized)

                    try:
                        self._persist_success(
                            connection,
                            run_id,
                            source_url,
                            attempt,
                            attempt_started_at,
                            promotions,
                            reviews,
                        )
                    except Exception as exc:
                        raise IngestionFailure(ERROR_PERSISTENCE, str(exc)) from exc
                    try:
                        dispatch_pending_notifications(
                            self.database_path, self.push_sender
                        )
                    except WatchlistDispatchError:
                        _LOGGER.exception(
                            "[%s] Promotion persisted; notification dispatch is deferred",
                            ERROR_NOTIFICATION_DISPATCH,
                        )
                    return IngestionResult(
                        run_id=run_id,
                        attempts=attempt,
                        promotions_created=len(promotions),
                        review_items_created=len(reviews),
                    )
                except Exception as exc:
                    last_error = exc
                    try:
                        self._record_failed_attempt(
                            connection, run_id, attempt, attempt_started_at, exc
                        )
                    except Exception as log_error:
                        raise IngestionRunError(
                            run_id,
                            attempt,
                            ERROR_PERSISTENCE,
                            f"Could not record failed attempt: {log_error}",
                        ) from log_error
                    if attempt < self.max_attempts:
                        try:
                            self.sleeper(
                                self.retry_delay_seconds * (2 ** (attempt - 1))
                            )
                        except Exception as sleep_error:
                            last_error = IngestionFailure(
                                ERROR_RETRY, str(sleep_error)
                            )
                            try:
                                connection.execute(
                                    """
                                    UPDATE ingestion_run_attempts
                                    SET error_code = ?, error = ?
                                    WHERE run_id = ? AND attempt_number = ?
                                    """,
                                    (
                                        ERROR_RETRY,
                                        str(sleep_error),
                                        run_id,
                                        attempt,
                                    ),
                                )
                                connection.commit()
                            except Exception as log_error:
                                raise IngestionRunError(
                                    run_id,
                                    attempt,
                                    ERROR_PERSISTENCE,
                                    f"Could not record retry failure: {log_error}",
                                ) from log_error
                            break

            assert last_error is not None
            error_code = getattr(last_error, "code", ERROR_UNKNOWN)
            completed_at = _utc_now()
            try:
                connection.execute(
                    """
                    UPDATE ingestion_runs
                    SET status = 'failed', completed_at = ?, attempts = ?,
                        error_code = ?, error = ?
                    WHERE id = ?
                    """,
                    (
                        completed_at,
                        attempts_used,
                        error_code,
                        str(last_error),
                        run_id,
                    ),
                )
                connection.commit()
            except Exception as exc:
                raise IngestionRunError(
                    run_id,
                    attempts_used,
                    ERROR_PERSISTENCE,
                    f"Could not finalize run log: {exc}",
                ) from exc
            raise IngestionRunError(
                run_id, attempts_used, error_code, str(last_error)
            ) from last_error