import base64
import http.client
import io
import json
import socket
import sqlite3
import tempfile
import threading
import unittest
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import Request, urlopen as _urllib_urlopen

import admin
import project


class _SocketPairResponse:
    def __init__(self, status, headers, body):
        self.status = status
        self.headers = headers
        self._body = body

    def read(self):
        return self._body

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        return False


def _urlopen_or_socketpair(server, req_or_url):
    try:
        return _urllib_urlopen(req_or_url)
    except URLError as exc:
        if not isinstance(exc.reason, PermissionError):
            raise
    req = Request(req_or_url) if isinstance(req_or_url, str) else req_or_url
    parsed = urlsplit(req.full_url)
    target = parsed.path or "/"
    if parsed.query:
        target += f"?{parsed.query}"
    headers = dict(req.header_items())
    if not any(key.lower() == "host" for key in headers):
        headers["Host"] = parsed.netloc
    client_sock, server_sock = socket.socketpair()

    def _serve_one():
        try:
            server.RequestHandlerClass(server_sock, ("127.0.0.1", 0), server)
        finally:
            server_sock.close()

    worker = threading.Thread(target=_serve_one, daemon=True)
    worker.start()
    conn = http.client.HTTPConnection("127.0.0.1", parsed.port or 80, timeout=5)
    try:
        conn.sock = client_sock
        conn.request(
            req.get_method(),
            target,
            body=req.data,
            headers=headers,
            encode_chunked=False,
        )
        resp = conn.getresponse()
        body = resp.read()
        if resp.status >= 400:
            raise HTTPError(
                req.full_url, resp.status, resp.reason, resp.headers, io.BytesIO(body)
            )
        return _SocketPairResponse(resp.status, resp.headers, body)
    finally:
        conn.close()
        worker.join(timeout=2)


_PIXEL_PNG = (
    "data:image/png;base64,"
    + base64.b64encode(b"\x89PNG\r\n\x1a\nsmall-image").decode("ascii")
)


class _ReviewModel:
    def extract_promotions(self, pdf_bytes, source_url):
        del pdf_bytes, source_url
        return [
            {
                "title": "Extracted title",
                "description": "Original description",
                "confidence": 0.4,
                "page_image_data": _PIXEL_PNG,
                "page_number": 2,
            }
        ]


class ReviewApplicationTests(unittest.TestCase):
    def setUp(self):
        self.temp_dir = tempfile.TemporaryDirectory()
        self.database_path = str(Path(self.temp_dir.name) / "admin.sqlite")
        worker = project.FlyerIngestionWorker(
            self.database_path,
            _ReviewModel(),
            pdf_fetcher=lambda _: b"%PDF-test",
            sleeper=lambda _: None,
        )
        self.worker_result = worker.ingest("https://flyers.example/source.pdf")
        self.application = admin.ReviewApplication(self.database_path)
        self.review_id = self.application.list_reviews()[0]["id"]

    def tearDown(self):
        self.temp_dir.cleanup()

    def test_telemetry_is_consent_gated_and_opt_out_erases_collected_data(self):
        anonymous_id = "e9c6eb20-16b2-4c25-aae2-90cf907ef7ef"
        with self.assertRaises(admin.TelemetryRequestError) as raised:
            self.application.record_analytics_event(
                anonymous_id=anonymous_id, event_name="map_open"
            )
        self.assertEqual(raised.exception.code, admin.ERROR_TELEMETRY_CONSENT)

        self.application.set_telemetry_consent(
            anonymous_id=anonymous_id, enabled=True
        )
        event = self.application.record_analytics_event(
            anonymous_id=anonymous_id, event_name="map_open"
        )
        crash = self.application.record_crash_report(
            anonymous_id=anonymous_id,
            error_code="APP-101",
            error_type="RuntimeError",
            app_version="1.2.3",
        )
        feedback = self.application.submit_feedback(
            anonymous_id=anonymous_id, message="The map filters are confusing."
        )
        self.assertTrue(event["id"])
        self.assertTrue(crash["id"])
        self.assertTrue(feedback["id"])

        self.application.set_telemetry_consent(
            anonymous_id=anonymous_id, enabled=False
        )
        with sqlite3.connect(self.database_path) as connection:
            self.assertEqual(
                connection.execute("SELECT count(*) FROM analytics_events").fetchone()[0],
                0,
            )
            self.assertEqual(
                connection.execute("SELECT count(*) FROM crash_reports").fetchone()[0],
                0,
            )
            self.assertEqual(
                connection.execute("SELECT count(*) FROM product_feedback").fetchone()[0],
                0,
            )
            self.assertEqual(
                connection.execute(
                    "SELECT count(*) FROM telemetry_consent WHERE anonymous_id = ?",
                    (anonymous_id,),
                ).fetchone()[0],
                0,
            )
        with self.assertRaises(admin.TelemetryRequestError) as raised:
            self.application.submit_feedback(
                anonymous_id=anonymous_id, message="No longer consented"
            )
        self.assertEqual(raised.exception.code, admin.ERROR_TELEMETRY_CONSENT)

    def test_telemetry_rejects_unallowlisted_events_and_crash_payload_fields(self):
        anonymous_id = "e9c6eb20-16b2-4c25-aae2-90cf907ef7ef"
        self.application.set_telemetry_consent(
            anonymous_id=anonymous_id, enabled=True
        )
        with self.assertRaises(admin.TelemetryRequestError) as raised:
            self.application.record_analytics_event(
                anonymous_id=anonymous_id, event_name="search_query"
            )
        self.assertEqual(raised.exception.code, admin.ERROR_TELEMETRY_INPUT)
        with self.assertRaises(TypeError):
            self.application.record_crash_report(
                anonymous_id=anonymous_id,
                error_code="APP-101",
                error_type="RuntimeError",
                app_version="1.2.3",
                # Stack traces and messages are intentionally not accepted.
                stack="sensitive data",
            )

    def test_http_telemetry_endpoints_enforce_consent_and_store_allowlisted_data(self):
        anonymous_id = "9b52779b-014e-459e-910d-c6f35f0f959b"
        server = admin.ReviewHTTPServer(("127.0.0.1", 0), self.application)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base_url = f"http://127.0.0.1:{server.server_port}"

        def request(method, path, body):
            return Request(
                f"{base_url}{path}",
                data=json.dumps(body).encode(),
                headers={"Content-Type": "application/json"},
                method=method,
            )

        try:
            with self.assertRaises(HTTPError) as raised:
                _urlopen_or_socketpair(
                    server,
                    request(
                        "POST",
                        "/api/analytics/events",
                        {"anonymous_id": anonymous_id, "event_name": "map_open"},
                    ),
                )
            self.assertEqual(raised.exception.code, 403)
            self.assertEqual(
                json.loads(raised.exception.read())["code"],
                admin.ERROR_TELEMETRY_CONSENT,
            )
            with _urlopen_or_socketpair(
                server,
                request(
                    "PUT",
                    "/api/privacy/consent",
                    {"anonymous_id": anonymous_id, "enabled": True},
                ),
            ) as response:
                self.assertEqual(json.loads(response.read())["enabled"], True)
            with _urlopen_or_socketpair(
                server,
                request(
                    "POST",
                    "/api/analytics/events",
                    {"anonymous_id": anonymous_id, "event_name": "navigate_tap"},
                ),
            ) as response:
                self.assertEqual(response.status, 201)
            with self.assertRaises(HTTPError) as raised:
                _urlopen_or_socketpair(
                    server,
                    request(
                        "POST",
                        "/api/crash-reports",
                        {
                            "anonymous_id": anonymous_id,
                            "error_code": "APP-101",
                            "error_type": "RuntimeError",
                            "app_version": "1.2.3",
                            "stack": "must not be accepted",
                        },
                    ),
                )
            self.assertEqual(raised.exception.code, 400)
            self.assertEqual(
                json.loads(raised.exception.read())["code"],
                admin.ERROR_TELEMETRY_INPUT,
            )
            with _urlopen_or_socketpair(
                server,
                request(
                    "POST",
                    "/api/crash-reports",
                    {
                        "anonymous_id": anonymous_id,
                        "error_code": "APP-101",
                        "error_type": "RuntimeError",
                        "app_version": "1.2.3",
                    },
                ),
            ) as response:
                self.assertEqual(response.status, 201)
            with _urlopen_or_socketpair(
                server,
                request(
                    "POST",
                    "/api/feedback",
                    {"anonymous_id": anonymous_id, "message": "Please improve filters."},
                ),
            ) as response:
                self.assertEqual(response.status, 201)
            with _urlopen_or_socketpair(
                server,
                request(
                    "PUT",
                    "/api/privacy/consent",
                    {"anonymous_id": anonymous_id, "enabled": False},
                ),
            ) as response:
                self.assertEqual(json.loads(response.read())["enabled"], False)
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_edit_approve_and_reports_are_linked_to_promotion(self):
        self.application.add_report(
            reporter="Shopper",
            report_text="The flyer date is hard to read.",
            review_item_id=self.review_id,
        )
        self.application.save_edits(
            self.review_id,
            {
                "title": "Corrected title",
                "description": "Verified details",
                "confidence": 0.91,
            },
        )
        approved = self.application.decide(self.review_id, "approve")

        self.assertEqual(approved["status"], "approved")
        self.assertTrue(approved["promotion_id"])
        self.assertEqual(len(approved["reports"]), 1)
        with sqlite3.connect(self.database_path) as connection:
            row = connection.execute(
                "SELECT title, description, confidence FROM promotions WHERE id = ?",
                (approved["promotion_id"],),
            ).fetchone()
            self.assertEqual(row, ("Corrected title", "Verified details", 0.91))
        self.assertEqual(
            len(self.application.get_promotion_reports(approved["promotion_id"])), 1
        )

    def test_approval_sends_a_match_for_the_inserted_promotion(self):
        review_database = str(Path(self.temp_dir.name) / "approval-watchlist.sqlite")
        worker = project.FlyerIngestionWorker(
            review_database,
            _ApprovalModel(),
            pdf_fetcher=lambda _: b"%PDF-test",
            sleeper=lambda _: None,
        )
        worker.ingest("https://flyers.example/approval.pdf")
        project.register_watchlist_user(
            review_database, "coffee-fan", ["coffee"], 51.5, -0.12, 3, "push-token"
        )
        sent = []
        application = admin.ReviewApplication(
            review_database,
            push_sender=lambda token, payload: sent.append((token, payload)),
        )
        review_id = application.list_reviews()[0]["id"]

        approved = application.decide(review_id, "approve")

        self.assertEqual(approved["status"], "approved")
        self.assertEqual(len(sent), 1)
        self.assertEqual(sent[0][0], "push-token")
        self.assertEqual(sent[0][1]["promotion_id"], approved["promotion_id"])

    def test_reports_remain_visible_after_approval(self):
        self.application.add_report(
            reporter="Shopper",
            report_text="Possible incorrect discount.",
            review_item_id=self.review_id,
        )
        approved = self.application.decide(self.review_id, "approve")
        report = self.application.get_review(self.review_id)["reports"][0]
        self.assertEqual(report["report_text"], "Possible incorrect discount.")
        self.assertEqual(report["promotion_id"], approved["promotion_id"])
        self.assertEqual(approved["status"], "approved")

    def test_reject_and_block_second_decision(self):
        rejected = self.application.decide(self.review_id, "reject")
        self.assertEqual(rejected["status"], "rejected")
        with self.assertRaises(admin.AdminRequestError) as raised:
            self.application.decide(self.review_id, "approve")
        self.assertEqual(raised.exception.status, 409)

    def test_invalid_values_block_approval_until_corrected(self):
        self.application.save_edits(
            self.review_id,
            {"title": "  ", "valid_from": "2026-04-04", "valid_to": "2026-04-03"},
        )
        with self.assertRaises(admin.AdminRequestError) as raised:
            self.application.decide(self.review_id, "approve")
        self.assertEqual(raised.exception.status, 422)

    def test_source_image_data_is_validated(self):
        content_type, image_data = self.application.get_source_image(self.review_id)
        self.assertEqual(content_type, "image/png")
        self.assertTrue(image_data.startswith(b"\x89PNG"))

    def test_invalid_report_target_returns_input_error(self):
        with self.assertRaises(admin.AdminRequestError) as raised:
            self.application.add_report(
                reporter="Shopper",
                report_text="Invalid target",
                review_item_id={"unexpected": "object"},
            )
        self.assertEqual(raised.exception.status, 400)
        self.assertEqual(raised.exception.code, admin.ERROR_REPORT_INPUT)

    def test_http_panel_exposes_queue_actions_and_source_image(self):
        server = admin.ReviewHTTPServer(("127.0.0.1", 0), self.application)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base_url = f"http://127.0.0.1:{server.server_port}"
        try:
            with _urlopen_or_socketpair(server, f"{base_url}/") as response:
                self.assertEqual(response.status, 200)
                self.assertIn(b"Promotion review", response.read())
            with _urlopen_or_socketpair(server, f"{base_url}/ERROR_FIXES.md") as response:
                self.assertEqual(response.status, 200)
                self.assertIn(b"ADMIN-NET-001", response.read())
            with _urlopen_or_socketpair(server, f"{base_url}/api/freshness") as response:
                self.assertEqual(response.status, 200)
                freshness = json.loads(response.read())
                self.assertIn("active_count", freshness)
                self.assertEqual(freshness["pending_review_count"], 1)
            with _urlopen_or_socketpair(server, f"{base_url}/api/review?status=pending") as response:
                queue = json.loads(response.read())
                self.assertEqual(queue[0]["id"], self.review_id)
            with _urlopen_or_socketpair(
                server, f"{base_url}/api/review/{self.review_id}/image"
            ) as response:
                self.assertEqual(response.headers["Content-Type"], "image/png")
                self.assertTrue(response.read().startswith(b"\x89PNG"))
            request = Request(
                f"{base_url}/api/review/{self.review_id}/decision",
                data=json.dumps({"action": "reject"}).encode(),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with _urlopen_or_socketpair(server, request) as response:
                self.assertEqual(json.loads(response.read())["status"], "rejected")
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_http_rejects_unknown_edit_fields(self):
        server = admin.ReviewHTTPServer(("127.0.0.1", 0), self.application)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            request = Request(
                f"http://127.0.0.1:{server.server_port}/api/review/{self.review_id}",
                data=json.dumps({"fields": {"unexpected": "value"}}).encode(),
                headers={"Content-Type": "application/json"},
                method="PUT",
            )
            with self.assertRaises(HTTPError) as raised:
                _urlopen_or_socketpair(server, request)
            self.assertEqual(raised.exception.code, 400)
            self.assertEqual(
                json.loads(raised.exception.read())["code"], admin.ERROR_INVALID_INPUT
            )
            self.assertEqual(
                self.application.get_review(self.review_id)["status"], "pending"
            )
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_server_rejects_non_loopback_bind_and_foreign_host(self):
        with self.assertRaisesRegex(ValueError, "loopback"):
            admin.ReviewHTTPServer(("0.0.0.0", 0), self.application)

        server = admin.ReviewHTTPServer(("127.0.0.1", 0), self.application)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            request = Request(
                f"http://127.0.0.1:{server.server_port}/api/review",
                headers={"Host": "attacker.example"},
            )
            with self.assertRaises(HTTPError) as raised:
                _urlopen_or_socketpair(server, request)
            self.assertEqual(raised.exception.code, 403)
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_existing_database_schema_is_migrated(self):
        legacy_path = str(Path(self.temp_dir.name) / "legacy.sqlite")
        with sqlite3.connect(legacy_path) as connection:
            connection.executescript(
                """
                CREATE TABLE ingestion_runs (
                    id TEXT PRIMARY KEY, source_url TEXT NOT NULL, status TEXT NOT NULL,
                    started_at TEXT NOT NULL, completed_at TEXT, attempts INTEGER NOT NULL,
                    promotions_created INTEGER NOT NULL, review_items_created INTEGER NOT NULL,
                    error TEXT
                );
                CREATE TABLE ingestion_run_attempts (
                    id INTEGER PRIMARY KEY, run_id TEXT NOT NULL, attempt_number INTEGER NOT NULL,
                    started_at TEXT NOT NULL, completed_at TEXT NOT NULL,
                    succeeded INTEGER NOT NULL, error TEXT
                );
                CREATE TABLE promotions (id TEXT PRIMARY KEY);
                CREATE TABLE promotion_review_queue (
                    id TEXT PRIMARY KEY, run_id TEXT NOT NULL, source_url TEXT NOT NULL,
                    candidate_json TEXT NOT NULL, validation_errors TEXT NOT NULL,
                    confidence REAL, status TEXT NOT NULL, created_at TEXT NOT NULL
                );
                """
            )

        admin.ReviewApplication(legacy_path)
        with sqlite3.connect(legacy_path) as connection:
            run_columns = {
                row[1] for row in connection.execute("PRAGMA table_info(ingestion_runs)")
            }
            attempt_columns = {
                row[1]
                for row in connection.execute("PRAGMA table_info(ingestion_run_attempts)")
            }
            review_columns = {
                row[1]
                for row in connection.execute("PRAGMA table_info(promotion_review_queue)")
            }
            promotion_columns = {
                row[1] for row in connection.execute("PRAGMA table_info(promotions)")
            }
            notification_columns = {
                row[1]
                for row in connection.execute("PRAGMA table_info(push_notifications)")
            }
            self.assertIn("error_code", run_columns)
            self.assertIn("error_code", attempt_columns)
            self.assertIn("promotion_id", review_columns)
            self.assertIn("latitude", promotion_columns)
            self.assertIn("longitude", promotion_columns)
            self.assertIn("attempted_at", notification_columns)

    def test_auto_actualise_removes_expired_stale_and_reported(self):
        run_id = self.worker_result.run_id
        with sqlite3.connect(self.database_path) as connection:
            connection.execute(
                """
                INSERT INTO promotions
                    (id, run_id, title, product, discount, valid_from, valid_to, terms,
                     latitude, longitude, source_url, confidence, created_at)
                VALUES
                    ('promo-fresh', ?, 'Fresh milk', 'Milk', '25% off',
                     date('now', '-1 day'), date('now', '+4 days'), 'In-store',
                     47.78, 22.86, 'https://www.lidl.ro/cataloage', 0.9, datetime('now', '-2 hours')),
                    ('promo-expired', ?, 'Expired butter', 'Butter', '30% off',
                     date('now', '-5 days'), date('now', '-1 day'), 'In-store',
                     47.78, 22.86, 'https://www.lidl.ro/cataloage', 0.9, datetime('now', '-1 day')),
                    ('promo-stale', ?, 'Stale coffee', 'Coffee', '20% off',
                     date('now', '-10 days'), date('now', '+5 days'), 'In-store',
                     47.78, 22.86, 'https://www.lidl.ro/cataloage', 0.9, datetime('now', '-10 days'))
                """,
                (run_id, run_id, run_id),
            )
            connection.commit()

        server = admin.ReviewHTTPServer(("127.0.0.1", 0), self.application)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            body = json.dumps({"max_age_days": 7}).encode("utf-8")
            request = Request(
                f"http://127.0.0.1:{server.server_port}/api/auto-actualise",
                data=body,
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with _urlopen_or_socketpair(server, request) as resp:
                payload = json.loads(resp.read().decode("utf-8"))
            self.assertEqual(payload["expired_removed"], 1)
            self.assertEqual(payload["stale_over_7d_removed"], 1)
            self.assertEqual(payload["active_remaining"], 1)
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


class _ApprovalModel:
    def extract_promotions(self, pdf_bytes, source_url):
        del pdf_bytes, source_url
        return [
            {
                "title": "Coffee promotion",
                "confidence": 0.4,
                "latitude": 51.5,
                "longitude": -0.12,
            }
        ]


if __name__ == "__main__":
    unittest.main()
