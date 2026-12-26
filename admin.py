"""Loopback web admin for queued promotions and their user reports."""

from __future__ import annotations

import argparse
import base64
import binascii
import ipaddress
import json
import logging
import re
import sqlite3
import uuid
from collections.abc import Mapping
from contextlib import closing
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlsplit

import project


_STATIC_DIR = Path(__file__).with_name("static")
_ERROR_FIXES_FILE = Path(__file__).with_name("ERROR_FIXES.md")
_MAX_REQUEST_BYTES = 64_000
_MAX_IMAGE_BYTES = 5_000_000
_IMAGE_DATA_URI = re.compile(
    r"^data:(image/(?:png|jpeg|webp));base64,([A-Za-z0-9+/]*={0,2})$"
)
_EDITABLE_FIELDS = frozenset(
    (*project._PROMOTION_FIELDS, *project._LOCATION_FIELDS, "confidence")
)
ERROR_INVALID_INPUT = "ADMIN-001"
ERROR_NOT_FOUND = "ADMIN-002"
ERROR_CONFLICT = "ADMIN-003"
ERROR_PROMOTION_VALIDATION = "ADMIN-004"
ERROR_REPORT_INPUT = "ADMIN-005"
ERROR_SOURCE_IMAGE = "ADMIN-006"
ERROR_SOURCE_PREVIEW = "ADMIN-007"
ERROR_ACCESS = "ADMIN-008"
ERROR_ROUTE = "ADMIN-009"
ERROR_INTERNAL = "ADMIN-500"
ERROR_TELEMETRY_INPUT = "TELEMETRY-001"
ERROR_TELEMETRY_CONSENT = "TELEMETRY-002"
ERROR_TELEMETRY_STORAGE = "TELEMETRY-003"
_ANALYTICS_EVENTS = frozenset(
    {"map_open", "filter_use", "promotion_view", "navigate_tap"}
)
_ERROR_CODE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
_ERROR_TYPE = re.compile(r"^[A-Za-z_][A-Za-z0-9_.]{0,99}$")
_APP_VERSION = re.compile(r"^[A-Za-z0-9][A-Za-z0-9.+_-]{0,31}$")


class AdminRequestError(Exception):
    def __init__(self, status: HTTPStatus, code: str, message: str) -> None:
        super().__init__(message)
        self.status = status
        self.code = code


class TelemetryRequestError(AdminRequestError):
    pass


def _json_value(row: sqlite3.Row, name: str, default: object = None) -> object:
    try:
        return json.loads(row[name])
    except (TypeError, json.JSONDecodeError):
        return default


class ReviewApplication:
    def __init__(
        self, database_path: str, push_sender: project.PushSender | None = None
    ) -> None:
        self.database_path = database_path
        self.push_sender = push_sender
        with closing(self._connect()) as connection:
            project.FlyerIngestionWorker._initialize_schema(connection)
            connection.commit()

    def _connect(self) -> sqlite3.Connection:
        connection = sqlite3.connect(self.database_path, timeout=30)
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA foreign_keys = ON")
        return connection

    @staticmethod
    def _anonymous_id(value: object) -> str:
        if not isinstance(value, str):
            raise TelemetryRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_TELEMETRY_INPUT,
                "anonymous_id must be a UUID",
            )
        try:
            return str(uuid.UUID(value))
        except ValueError as exc:
            raise TelemetryRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_TELEMETRY_INPUT,
                "anonymous_id must be a UUID",
            ) from exc

    @staticmethod
    def _validate_payload_fields(
        body: Mapping[str, object], required: set[str]
    ) -> None:
        if set(body) != required:
            raise TelemetryRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_TELEMETRY_INPUT,
                "Request contains missing or unsupported fields",
            )

    @staticmethod
    def _telemetry_storage_error() -> TelemetryRequestError:
        return TelemetryRequestError(
            HTTPStatus.INTERNAL_SERVER_ERROR,
            ERROR_TELEMETRY_STORAGE,
            "Telemetry data could not be stored",
        )

    def set_telemetry_consent(
        self, *, anonymous_id: object, enabled: object
    ) -> dict[str, object]:
        if not isinstance(enabled, bool):
            raise TelemetryRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_TELEMETRY_INPUT,
                "enabled must be a boolean",
            )
        client_id = self._anonymous_id(anonymous_id)
        updated_at = project._utc_now()
        try:
            with closing(self._connect()) as connection:
                connection.execute("BEGIN IMMEDIATE")
                connection.execute(
                    """
                    INSERT INTO telemetry_consent (anonymous_id, enabled, updated_at)
                    VALUES (?, ?, ?)
                    ON CONFLICT(anonymous_id) DO UPDATE SET
                        enabled = excluded.enabled,
                        updated_at = excluded.updated_at
                    """,
                    (client_id, int(enabled), updated_at),
                )
                if not enabled:
                    connection.execute(
                        "DELETE FROM telemetry_consent WHERE anonymous_id = ?",
                        (client_id,),
                    )
                connection.commit()
        except sqlite3.Error as exc:
            raise self._telemetry_storage_error() from exc
        return {"anonymous_id": client_id, "enabled": enabled}

    def record_analytics_event(
        self, *, anonymous_id: object, event_name: object
    ) -> dict[str, object]:
        client_id = self._anonymous_id(anonymous_id)
        if not isinstance(event_name, str) or event_name not in _ANALYTICS_EVENTS:
            raise TelemetryRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_TELEMETRY_INPUT,
                "event_name is not an allowed analytics event",
            )
        event_id = str(uuid.uuid4())
        occurred_at = project._utc_now()
        try:
            with closing(self._connect()) as connection:
                connection.execute("BEGIN IMMEDIATE")
                consent = connection.execute(
                    "SELECT enabled FROM telemetry_consent WHERE anonymous_id = ?",
                    (client_id,),
                ).fetchone()
                if consent is None or not consent["enabled"]:
                    connection.rollback()
                    raise TelemetryRequestError(
                        HTTPStatus.FORBIDDEN,
                        ERROR_TELEMETRY_CONSENT,
                        "Analytics consent is not enabled",
                    )
                connection.execute(
                    """
                    INSERT INTO analytics_events
                        (id, anonymous_id, event_name, occurred_at)
                    VALUES (?, ?, ?, ?)
                    """,
                    (event_id, client_id, event_name, occurred_at),
                )
                connection.commit()
        except TelemetryRequestError:
            raise
        except sqlite3.Error as exc:
            raise self._telemetry_storage_error() from exc
        return {"id": event_id, "event_name": event_name, "occurred_at": occurred_at}

    def record_crash_report(
        self,
        *,
        anonymous_id: object,
        error_code: object,
        error_type: object,
        app_version: object,
    ) -> dict[str, object]:
        client_id = self._anonymous_id(anonymous_id)
        if not isinstance(error_code, str) or not _ERROR_CODE.fullmatch(error_code):
            raise TelemetryRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_TELEMETRY_INPUT,
                "error_code must be a short stable code",
            )
        if not isinstance(error_type, str) or not _ERROR_TYPE.fullmatch(error_type):
            raise TelemetryRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_TELEMETRY_INPUT,
                "error_type must be a class-like identifier",
            )
        if not isinstance(app_version, str) or not _APP_VERSION.fullmatch(app_version):
            raise TelemetryRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_TELEMETRY_INPUT,
                "app_version must be a short version identifier",
            )
        report_id = str(uuid.uuid4())
        occurred_at = project._utc_now()
        try:
            with closing(self._connect()) as connection:
                connection.execute("BEGIN IMMEDIATE")
                consent = connection.execute(
                    "SELECT enabled FROM telemetry_consent WHERE anonymous_id = ?",
                    (client_id,),
                ).fetchone()
                if consent is None or not consent["enabled"]:
                    connection.rollback()
                    raise TelemetryRequestError(
                        HTTPStatus.FORBIDDEN,
                        ERROR_TELEMETRY_CONSENT,
                        "Crash reporting consent is not enabled",
                    )
                connection.execute(
                    """
                    INSERT INTO crash_reports
                        (id, anonymous_id, error_code, error_type, app_version, occurred_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    (
                        report_id,
                        client_id,
                        error_code,
                        error_type,
                        app_version,
                        occurred_at,
                    ),
                )
                connection.commit()
        except TelemetryRequestError:
            raise
        except sqlite3.Error as exc:
            raise self._telemetry_storage_error() from exc
        return {"id": report_id, "occurred_at": occurred_at}

    def submit_feedback(
        self, *, anonymous_id: object, message: object
    ) -> dict[str, object]:
        client_id = self._anonymous_id(anonymous_id)
        if (
            not isinstance(message, str)
            or not message.strip()
            or len(message) > 2000
        ):
            raise TelemetryRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_TELEMETRY_INPUT,
                "message must be 1-2000 characters",
            )
        feedback_id = str(uuid.uuid4())
        submitted_at = project._utc_now()
        try:
            with closing(self._connect()) as connection:
                connection.execute("BEGIN IMMEDIATE")
                consent = connection.execute(
                    "SELECT enabled FROM telemetry_consent WHERE anonymous_id = ?",
                    (client_id,),
                ).fetchone()
                if consent is None or not consent["enabled"]:
                    connection.rollback()
                    raise TelemetryRequestError(
                        HTTPStatus.FORBIDDEN,
                        ERROR_TELEMETRY_CONSENT,
                        "Feedback submission is disabled without consent",
                    )
                connection.execute(
                    """
                    INSERT INTO product_feedback
                        (id, anonymous_id, message, submitted_at)
                    VALUES (?, ?, ?, ?)
                    """,
                    (feedback_id, client_id, message.strip(), submitted_at),
                )
                connection.commit()
        except TelemetryRequestError:
            raise
        except sqlite3.Error as exc:
            raise self._telemetry_storage_error() from exc
        return {"id": feedback_id, "submitted_at": submitted_at}

    @staticmethod
    def _review_json(row: sqlite3.Row) -> dict[str, object]:
        candidate = _json_value(row, "candidate_json", {})
        if not isinstance(candidate, dict):
            candidate = {}
        return {
            "id": row["id"],
            "source_url": row["source_url"],
            "candidate": candidate,
            "validation_errors": _json_value(row, "validation_errors", []),
            "confidence": row["confidence"],
            "status": row["status"],
            "promotion_id": row["promotion_id"],
            "created_at": row["created_at"],
        }

    def list_reviews(self, status: str = "pending") -> list[dict[str, object]]:
        if status not in {"pending", "approved", "rejected"}:
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST, ERROR_INVALID_INPUT, "Invalid review status"
            )
        with closing(self._connect()) as connection:
            rows = connection.execute(
                """
                SELECT id, source_url, candidate_json, validation_errors,
                       confidence, status, promotion_id, created_at
                FROM promotion_review_queue
                WHERE status = ?
                ORDER BY created_at, id
                """,
                (status,),
            ).fetchall()
        return [self._review_json(row) for row in rows]

    def get_review(self, review_id: str) -> dict[str, object]:
        with closing(self._connect()) as connection:
            row = connection.execute(
                """
                SELECT id, source_url, candidate_json, validation_errors,
                       confidence, status, promotion_id, created_at
                FROM promotion_review_queue WHERE id = ?
                """,
                (review_id,),
            ).fetchone()
            if row is None:
                raise AdminRequestError(
                    HTTPStatus.NOT_FOUND, ERROR_NOT_FOUND, "Review item not found"
                )
            item = self._review_json(row)
            reports = connection.execute(
                """
                SELECT id, promotion_id, reporter, report_text, created_at
                FROM user_reports
                WHERE review_item_id = ?
                   OR (? IS NOT NULL AND promotion_id = ?)
                ORDER BY created_at DESC, id
                """,
                (review_id, row["promotion_id"], row["promotion_id"]),
            ).fetchall()
        item["reports"] = [dict(report) for report in reports]
        return item

    def get_promotion_reports(self, promotion_id: str) -> list[dict[str, object]]:
        with closing(self._connect()) as connection:
            exists = connection.execute(
                "SELECT 1 FROM promotions WHERE id = ?", (promotion_id,)
            ).fetchone()
            if exists is None:
                raise AdminRequestError(
                    HTTPStatus.NOT_FOUND, ERROR_NOT_FOUND, "Promotion not found"
                )
            rows = connection.execute(
                """
                SELECT id, reporter, report_text, created_at
                FROM user_reports WHERE promotion_id = ?
                ORDER BY created_at DESC, id
                """,
                (promotion_id,),
            ).fetchall()
        return [dict(row) for row in rows]

    def save_edits(
        self, review_id: str, fields: Mapping[str, object]
    ) -> dict[str, object]:
        if not isinstance(fields, Mapping):
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST, ERROR_INVALID_INPUT, "fields must be an object"
            )
        if set(fields) - _EDITABLE_FIELDS:
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST, ERROR_INVALID_INPUT, "Unknown promotion field"
            )

        with closing(self._connect()) as connection:
            row = connection.execute(
                "SELECT * FROM promotion_review_queue WHERE id = ?", (review_id,)
            ).fetchone()
            if row is None:
                raise AdminRequestError(
                    HTTPStatus.NOT_FOUND, ERROR_NOT_FOUND, "Review item not found"
                )
            if row["status"] != "pending":
                raise AdminRequestError(
                    HTTPStatus.CONFLICT,
                    ERROR_CONFLICT,
                    "Only pending review items can be edited",
                )
            candidate = _json_value(row, "candidate_json", {})
            if not isinstance(candidate, dict):
                candidate = {}
            candidate.update(fields)
            normalized, errors = project._validate_candidate(candidate, 0)
            candidate.update(normalized)
            with connection:
                connection.execute(
                    """
                    UPDATE promotion_review_queue
                    SET candidate_json = ?, validation_errors = ?, confidence = ?
                    WHERE id = ? AND status = 'pending'
                    """,
                    (
                        json.dumps(candidate, ensure_ascii=False),
                        json.dumps(errors, ensure_ascii=False),
                        normalized["confidence"],
                        review_id,
                    ),
                )
        return self.get_review(review_id)

    def decide(self, review_id: str, action: str) -> dict[str, object]:
        if action not in {"approve", "reject"}:
            raise AdminRequestError(
                HTTPStatus.NOT_FOUND, ERROR_INVALID_INPUT, "Unknown review action"
            )

        with closing(self._connect()) as connection:
            connection.execute("BEGIN IMMEDIATE")
            row = connection.execute(
                "SELECT * FROM promotion_review_queue WHERE id = ?", (review_id,)
            ).fetchone()
            if row is None:
                connection.rollback()
                raise AdminRequestError(
                    HTTPStatus.NOT_FOUND, ERROR_NOT_FOUND, "Review item not found"
                )
            if row["status"] != "pending":
                connection.rollback()
                raise AdminRequestError(
                    HTTPStatus.CONFLICT,
                    ERROR_CONFLICT,
                    "Review item has already been decided",
                )

            if action == "approve":
                candidate = _json_value(row, "candidate_json", {})
                if not isinstance(candidate, dict):
                    candidate = {}
                normalized, errors = project._validate_candidate(candidate, 0)
                if errors:
                    connection.rollback()
                    raise AdminRequestError(
                        HTTPStatus.UNPROCESSABLE_ENTITY,
                        ERROR_PROMOTION_VALIDATION,
                        "Correct validation errors before approving",
                    )
                promotion_id = str(uuid.uuid4())
                created_at = project._utc_now()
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
                        row["run_id"],
                        row["source_url"],
                        normalized["title"],
                        normalized["description"],
                        normalized["product"],
                        normalized["discount"],
                        normalized["valid_from"],
                        normalized["valid_to"],
                        normalized["terms"],
                        normalized["latitude"],
                        normalized["longitude"],
                        normalized["confidence"],
                        created_at,
                    ),
                )
                project._queue_promotion_notifications(
                    connection, promotion_id, normalized, created_at
                )
                connection.execute(
                    """
                    UPDATE promotion_review_queue
                    SET status = 'approved', promotion_id = ?
                    WHERE id = ? AND status = 'pending'
                    """,
                    (promotion_id, review_id),
                )
                connection.execute(
                    """
                    UPDATE user_reports SET promotion_id = ?
                    WHERE review_item_id = ? AND promotion_id IS NULL
                    """,
                    (promotion_id, review_id),
                )
            else:
                connection.execute(
                    "UPDATE promotion_review_queue SET status = 'rejected' "
                    "WHERE id = ? AND status = 'pending'",
                    (review_id,),
                )
            connection.commit()
        if action == "approve":
            try:
                project.dispatch_pending_notifications(
                    self.database_path, self.push_sender
                )
            except project.WatchlistDispatchError:
                logging.getLogger(__name__).exception(
                    "[%s] Promotion approved; notification dispatch is deferred",
                    project.ERROR_NOTIFICATION_DISPATCH,
                )
        return self.get_review(review_id)

    def add_report(
        self,
        *,
        reporter: object,
        report_text: object,
        review_item_id: object = None,
        promotion_id: object = None,
    ) -> dict[str, object]:
        if not isinstance(reporter, str) or not reporter.strip() or len(reporter) > 200:
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_REPORT_INPUT,
                "reporter must be 1-200 characters",
            )
        if (
            not isinstance(report_text, str)
            or not report_text.strip()
            or len(report_text) > 4000
        ):
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_REPORT_INPUT,
                "report_text must be 1-4000 characters",
            )
        if review_item_id is None and promotion_id is None:
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_REPORT_INPUT,
                "A review_item_id or promotion_id is required",
            )
        for identifier in (review_item_id, promotion_id):
            if identifier is None:
                continue
            if not isinstance(identifier, str):
                raise AdminRequestError(
                    HTTPStatus.BAD_REQUEST,
                    ERROR_REPORT_INPUT,
                    "Report target IDs must be UUID strings",
                )
            try:
                uuid.UUID(identifier)
            except ValueError as exc:
                raise AdminRequestError(
                    HTTPStatus.BAD_REQUEST,
                    ERROR_REPORT_INPUT,
                    "Report target IDs must be UUID strings",
                ) from exc

        report_id = str(uuid.uuid4())
        with closing(self._connect()) as connection:
            if review_item_id is not None and not connection.execute(
                "SELECT 1 FROM promotion_review_queue WHERE id = ?",
                (review_item_id,),
            ).fetchone():
                raise AdminRequestError(
                    HTTPStatus.NOT_FOUND, ERROR_NOT_FOUND, "Review item not found"
                )
            if promotion_id is not None and not connection.execute(
                "SELECT 1 FROM promotions WHERE id = ?", (promotion_id,)
            ).fetchone():
                raise AdminRequestError(
                    HTTPStatus.NOT_FOUND, ERROR_NOT_FOUND, "Promotion not found"
                )
            created_at = project._utc_now()
            with connection:
                connection.execute(
                    """
                    INSERT INTO user_reports
                        (id, review_item_id, promotion_id, reporter, report_text, created_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    (
                        report_id,
                        review_item_id,
                        promotion_id,
                        reporter.strip(),
                        report_text.strip(),
                        created_at,
                    ),
                )
        return {
            "id": report_id,
            "review_item_id": review_item_id,
            "promotion_id": promotion_id,
            "reporter": reporter.strip(),
            "report_text": report_text.strip(),
            "created_at": created_at,
        }

    def get_source_image(self, review_id: str) -> tuple[str, bytes]:
        item = self.get_review(review_id)
        candidate = item["candidate"]
        assert isinstance(candidate, dict)
        image_data = candidate.get("page_image_data")
        if not isinstance(image_data, str):
            raise AdminRequestError(
                HTTPStatus.NOT_FOUND,
                ERROR_SOURCE_IMAGE,
                "No source image is attached",
            )
        match = _IMAGE_DATA_URI.fullmatch(image_data)
        if match is None:
            raise AdminRequestError(
                HTTPStatus.NOT_FOUND,
                ERROR_SOURCE_IMAGE,
                "No supported source image is attached",
            )
        if len(match.group(2)) > ((_MAX_IMAGE_BYTES + 2) // 3) * 4:
            raise AdminRequestError(
                HTTPStatus.NOT_FOUND,
                ERROR_SOURCE_IMAGE,
                "Attached source image is invalid",
            )
        try:
            image_bytes = base64.b64decode(match.group(2), validate=True)
        except (binascii.Error, ValueError):
            raise AdminRequestError(
                HTTPStatus.NOT_FOUND,
                ERROR_SOURCE_IMAGE,
                "Attached source image is invalid",
            ) from None
        if not image_bytes or len(image_bytes) > _MAX_IMAGE_BYTES:
            raise AdminRequestError(
                HTTPStatus.NOT_FOUND,
                ERROR_SOURCE_IMAGE,
                "Attached source image is invalid",
            )
        signatures = {
            "image/png": image_bytes.startswith(b"\x89PNG\r\n\x1a\n"),
            "image/jpeg": image_bytes.startswith(b"\xff\xd8\xff"),
            "image/webp": (
                len(image_bytes) >= 12
                and image_bytes[:4] == b"RIFF"
                and image_bytes[8:12] == b"WEBP"
            ),
        }
        if not signatures[match.group(1)]:
            raise AdminRequestError(
                HTTPStatus.NOT_FOUND,
                ERROR_SOURCE_IMAGE,
                "Attached image does not match its format",
            )
        return match.group(1), image_bytes

    def get_source_pdf(self, review_id: str) -> bytes:
        item = self.get_review(review_id)
        source_url = item["source_url"]
        assert isinstance(source_url, str)
        try:
            return project.fetch_pdf(source_url)
        except (RuntimeError, ValueError) as exc:
            logging.getLogger(__name__).warning(
                "[%s] Failed loading flyer preview (%s)",
                ERROR_SOURCE_PREVIEW,
                type(exc).__name__,
            )
            raise AdminRequestError(
                HTTPStatus.BAD_GATEWAY,
                ERROR_SOURCE_PREVIEW,
                "Could not load flyer preview from the source URL.",
            ) from exc

    def freshness_summary(self) -> dict[str, object]:
        with closing(self._connect()) as connection:
            active_row = connection.execute(
                """
                SELECT COUNT(*) AS active_count,
                       MAX(created_at) AS newest_promotion_at,
                       SUM(
                         CASE
                           WHEN valid_to IS NOT NULL
                            AND valid_to >= date('now')
                            AND valid_to <= date('now', '+2 days')
                           THEN 1 ELSE 0
                         END
                       ) AS expiring_48h
                FROM promotions
                """
            ).fetchone()
            pending_row = connection.execute(
                "SELECT COUNT(*) AS pending_count FROM promotion_review_queue WHERE status = 'pending'"
            ).fetchone()
        active_count = int(active_row["active_count"] or 0) if active_row else 0
        expiring_48h = int(active_row["expiring_48h"] or 0) if active_row else 0
        return {
            "active_count": active_count,
            "newest_promotion_at": active_row["newest_promotion_at"] if active_row else None,
            "expiring_48h_share": (expiring_48h / active_count) if active_count > 0 else 0.0,
            "pending_review_count": int(pending_row["pending_count"] or 0) if pending_row else 0,
        }

    def auto_actualise(self, *, max_age_days: int = 7) -> dict[str, object]:
        days = max(1, min(30, int(max_age_days)))
        day_window = f"-{days} days"
        with closing(self._connect()) as connection:
            with connection:
                expired_cur = connection.execute(
                    """
                    DELETE FROM promotions
                    WHERE valid_to IS NOT NULL AND valid_to < date('now')
                    """
                )
                expired_removed = int(expired_cur.rowcount or 0)
                stale_cur = connection.execute(
                    """
                    DELETE FROM promotions
                    WHERE (valid_from IS NOT NULL AND valid_from < date('now', ?))
                       OR created_at < datetime('now', ?)
                    """,
                    (day_window, day_window),
                )
                stale_removed = int(stale_cur.rowcount or 0)
                reported_cur = connection.execute(
                    """
                    DELETE FROM promotions
                    WHERE id IN (
                        SELECT promotion_id
                        FROM user_reports
                        WHERE promotion_id IS NOT NULL
                        GROUP BY promotion_id
                        HAVING COUNT(DISTINCT LOWER(reporter)) >= 3
                    )
                    """
                )
                reported_removed = int(reported_cur.rowcount or 0)
                remaining_row = connection.execute(
                    "SELECT COUNT(*) AS active_count FROM promotions"
                ).fetchone()
        return {
            "actualised_at": project._utc_now(),
            "max_age_days": days,
            "expired_removed": expired_removed,
            "stale_over_7d_removed": stale_removed,
            "reported_removed": reported_removed,
            "active_remaining": int(remaining_row["active_count"] or 0) if remaining_row else 0,
        }


class ReviewRequestHandler(BaseHTTPRequestHandler):
    server: "ReviewHTTPServer"

    def _send(
        self,
        status: HTTPStatus,
        body: bytes,
        content_type: str,
        *,
        cache_control: str = "no-store",
    ) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", cache_control)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header(
            "Permissions-Policy", "geolocation=(), camera=(), microphone=()"
        )
        self.send_header(
            "Content-Security-Policy",
            "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
            "img-src 'self' data:; frame-src 'self' blob:; object-src 'none'; "
            "base-uri 'self'; frame-ancestors 'none'",
        )
        self.end_headers()
        self.wfile.write(body)

    def _send_json(self, status: HTTPStatus, value: object) -> None:
        self._send(
            status,
            json.dumps(value, ensure_ascii=False).encode("utf-8"),
            "application/json; charset=utf-8",
        )

    def _read_json(self) -> object:
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError as exc:
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_INVALID_INPUT,
                "Invalid Content-Length",
            ) from exc
        if length < 1 or length > _MAX_REQUEST_BYTES:
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST, ERROR_INVALID_INPUT, "Invalid request size"
            )
        try:
            value = json.loads(self.rfile.read(length))
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_INVALID_INPUT,
                "Request body must be valid JSON",
            ) from exc
        if not isinstance(value, dict):
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST,
                ERROR_INVALID_INPUT,
                "JSON body must be an object",
            )
        return value

    def _dispatch(self) -> None:
        parsed = urlsplit(self.path)
        path = unquote(parsed.path)
        application = self.server.application
        host_header = self.headers.get("Host", "")
        request_host = urlsplit(f"//{host_header}").hostname
        if not request_host:
            raise AdminRequestError(
                HTTPStatus.BAD_REQUEST, ERROR_ACCESS, "Invalid Host header"
            )
        try:
            host_is_loopback = ipaddress.ip_address(request_host).is_loopback
        except ValueError:
            host_is_loopback = request_host.lower() == "localhost"
        if not host_is_loopback:
            raise AdminRequestError(
                HTTPStatus.FORBIDDEN,
                ERROR_ACCESS,
                "Only loopback requests are allowed",
            )
        origin = self.headers.get("Origin")
        if origin:
            parsed_origin = urlsplit(origin)
            if (
                parsed_origin.scheme not in {"http", "https"}
                or parsed_origin.netloc.lower() != host_header.lower()
            ):
                raise AdminRequestError(
                    HTTPStatus.FORBIDDEN,
                    ERROR_ACCESS,
                    "Cross-origin requests are not allowed",
                )
        fetch_site = (self.headers.get("Sec-Fetch-Site") or "").strip().lower()
        if self.command in {"POST", "PUT", "DELETE", "PATCH"} and fetch_site == "cross-site":
            raise AdminRequestError(
                HTTPStatus.FORBIDDEN,
                ERROR_ACCESS,
                "Cross-site mutating requests are not allowed",
            )

        if self.command == "GET" and path == "/":
            self._send(
                HTTPStatus.OK,
                (_STATIC_DIR / "index.html").read_bytes(),
                "text/html; charset=utf-8",
            )
            return
        if self.command == "GET" and path == "/ERROR_FIXES.md":
            self._send(
                HTTPStatus.OK,
                _ERROR_FIXES_FILE.read_bytes(),
                "text/markdown; charset=utf-8",
            )
            return
        if self.command == "GET" and path in {
            "/admin.css",
            "/admin.js",
        }:
            asset = path.lstrip("/")
            content_type = "text/css; charset=utf-8" if asset.endswith(".css") else "text/javascript; charset=utf-8"
            self._send(
                HTTPStatus.OK, (_STATIC_DIR / asset).read_bytes(), content_type
            )
            return

        if self.command == "GET" and path == "/api/review":
            query = parse_qs(parsed.query)
            status = query.get("status", ["pending"])[0]
            self._send_json(HTTPStatus.OK, application.list_reviews(status))
            return
        if self.command == "GET" and path == "/api/freshness":
            self._send_json(HTTPStatus.OK, application.freshness_summary())
            return
        if self.command == "POST" and path == "/api/auto-actualise":
            length = int(self.headers.get("Content-Length", "0") or "0")
            body = self._read_json() if length > 0 else {}
            raw_days = body.get("max_age_days", 7) if isinstance(body, dict) else 7
            try:
                max_age_days = int(raw_days)
            except (TypeError, ValueError) as exc:
                raise AdminRequestError(
                    HTTPStatus.BAD_REQUEST,
                    ERROR_INVALID_INPUT,
                    "max_age_days must be an integer",
                ) from exc
            self._send_json(
                HTTPStatus.OK,
                application.auto_actualise(max_age_days=max_age_days),
            )
            return
        if self.command == "POST" and path == "/api/reports":
            body = self._read_json()
            report = application.add_report(
                reporter=body.get("reporter"),
                report_text=body.get("report_text"),
                review_item_id=body.get("review_item_id"),
                promotion_id=body.get("promotion_id"),
            )
            self._send_json(HTTPStatus.CREATED, report)
            return
        if self.command == "PUT" and path == "/api/privacy/consent":
            body = self._read_json()
            application._validate_payload_fields(body, {"anonymous_id", "enabled"})
            self._send_json(
                HTTPStatus.OK,
                application.set_telemetry_consent(
                    anonymous_id=body["anonymous_id"], enabled=body["enabled"]
                ),
            )
            return
        if self.command == "POST" and path == "/api/analytics/events":
            body = self._read_json()
            application._validate_payload_fields(body, {"anonymous_id", "event_name"})
            self._send_json(
                HTTPStatus.CREATED,
                application.record_analytics_event(
                    anonymous_id=body["anonymous_id"],
                    event_name=body["event_name"],
                ),
            )
            return
        if self.command == "POST" and path == "/api/crash-reports":
            body = self._read_json()
            application._validate_payload_fields(
                body, {"anonymous_id", "error_code", "error_type", "app_version"}
            )
            self._send_json(
                HTTPStatus.CREATED,
                application.record_crash_report(
                    anonymous_id=body["anonymous_id"],
                    error_code=body["error_code"],
                    error_type=body["error_type"],
                    app_version=body["app_version"],
                ),
            )
            return
        if self.command == "POST" and path == "/api/feedback":
            body = self._read_json()
            application._validate_payload_fields(body, {"anonymous_id", "message"})
            self._send_json(
                HTTPStatus.CREATED,
                application.submit_feedback(
                    anonymous_id=body["anonymous_id"], message=body["message"]
                ),
            )
            return

        parts = path.strip("/").split("/")
        if len(parts) == 4 and parts[:2] == ["api", "promotions"] and parts[3] == "reports" and self.command == "GET":
            promotion_id = parts[2]
            self._send_json(
                HTTPStatus.OK, application.get_promotion_reports(promotion_id)
            )
            return
        if len(parts) >= 3 and parts[:2] == ["api", "review"]:
            review_id = parts[2]
            try:
                uuid.UUID(review_id)
            except ValueError as exc:
                raise AdminRequestError(
                    HTTPStatus.NOT_FOUND, ERROR_NOT_FOUND, "Review item not found"
                ) from exc

            if len(parts) == 3 and self.command == "GET":
                self._send_json(HTTPStatus.OK, application.get_review(review_id))
                return
            if len(parts) == 3 and self.command == "PUT":
                body = self._read_json()
                self._send_json(
                    HTTPStatus.OK,
                    application.save_edits(review_id, body.get("fields")),
                )
                return
            if len(parts) == 4 and parts[3] == "decision" and self.command == "POST":
                body = self._read_json()
                self._send_json(
                    HTTPStatus.OK,
                    application.decide(review_id, body.get("action", "")),
                )
                return
            if len(parts) == 4 and parts[3] == "image" and self.command == "GET":
                content_type, image_bytes = application.get_source_image(review_id)
                self._send(HTTPStatus.OK, image_bytes, content_type)
                return
            if len(parts) == 4 and parts[3] == "source.pdf" and self.command == "GET":
                pdf_bytes = application.get_source_pdf(review_id)
                self._send(HTTPStatus.OK, pdf_bytes, "application/pdf")
                return
            if len(parts) == 4 and parts[3] == "reports" and self.command == "GET":
                item = application.get_review(review_id)
                self._send_json(HTTPStatus.OK, item["reports"])
                return

        raise AdminRequestError(
            HTTPStatus.NOT_FOUND, ERROR_ROUTE, "Endpoint not found"
        )

    def _handle_request(self) -> None:
        try:
            self._dispatch()
        except AdminRequestError as exc:
            self._send_json(exc.status, {"code": exc.code, "error": str(exc)})
        except (OSError, sqlite3.Error):
            logging.exception("Admin request failed")
            self._send_json(
                HTTPStatus.INTERNAL_SERVER_ERROR,
                {
                    "code": ERROR_INTERNAL,
                    "error": "Internal server error",
                },
            )
        except Exception:
            logging.exception("Unexpected admin request failure")
            self._send_json(
                HTTPStatus.INTERNAL_SERVER_ERROR,
                {
                    "code": ERROR_INTERNAL,
                    "error": "Internal server error",
                },
            )

    def do_GET(self) -> None:
        self._handle_request()

    def do_POST(self) -> None:
        self._handle_request()

    def do_PUT(self) -> None:
        self._handle_request()

    def log_message(self, format_string: str, *args: object) -> None:
        del format_string, args
        logging.info("Admin request handled")


class ReviewHTTPServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address: tuple[str, int], application: ReviewApplication) -> None:
        try:
            if not ipaddress.ip_address(address[0]).is_loopback:
                raise ValueError("Admin server must bind to a loopback IP address")
        except ValueError as exc:
            raise ValueError("Admin server must bind to a loopback IP address") from exc
        self.application = application
        super().__init__(address, ReviewRequestHandler)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", required=True, help="SQLite database path")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8080)
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")

    application = ReviewApplication(args.database)
    server = ReviewHTTPServer((args.host, args.port), application)
    logging.info(
        "Promotion review panel listening at http://%s:%d",
        server.server_address[0],
        server.server_address[1],
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        logging.info("Stopping promotion review panel")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
