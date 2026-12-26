import io
import json
import socket
import sqlite3
import tempfile
import threading
import unittest
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest.mock import patch

import project


class _SequenceModel:
    def __init__(self, outputs):
        self.outputs = iter(outputs)
        self.calls = 0

    def extract_promotions(self, pdf_bytes, source_url):
        del pdf_bytes, source_url
        self.calls += 1
        output = next(self.outputs)
        if isinstance(output, Exception):
            raise output
        return output


class FlyerIngestionWorkerTests(unittest.TestCase):
    def setUp(self):
        self.temp_dir = tempfile.TemporaryDirectory()
        self.database_path = str(Path(self.temp_dir.name) / "ingestion.sqlite")

    def tearDown(self):
        self.temp_dir.cleanup()

    def _rows(self, query, parameters=()):
        with sqlite3.connect(self.database_path) as connection:
            return connection.execute(query, parameters).fetchall()

    def test_retries_then_persists_valid_and_review_candidates(self):
        model = _SequenceModel(
            [
                RuntimeError("temporary model failure"),
                [
                    {
                        "title": "Apples on sale",
                        "discount": "20%",
                        "valid_from": "2026-03-01",
                        "valid_to": "2026-03-31",
                        "confidence": 0.94,
                    },
                    {"title": "Uncertain deal", "confidence": 0.4},
                    {
                        "title": "Malformed dates",
                        "valid_from": "20260301",
                        "confidence": 0.9,
                    },
                ],
            ]
        )
        worker = project.FlyerIngestionWorker(
            self.database_path,
            model,
            max_attempts=3,
            retry_delay_seconds=0,
            pdf_fetcher=lambda _: b"%PDF-test",
            sleeper=lambda _: None,
        )

        result = worker.ingest("https://flyers.example/flyer.pdf")

        self.assertEqual((result.attempts, result.promotions_created, result.review_items_created), (2, 1, 2))
        self.assertEqual(
            self._rows(
                "SELECT status, attempts FROM ingestion_runs WHERE id = ?",
                (result.run_id,),
            ),
            [("succeeded", 2)],
        )
        self.assertEqual(
            self._rows(
                "SELECT succeeded FROM ingestion_run_attempts WHERE run_id = ? ORDER BY attempt_number",
                (result.run_id,),
            ),
            [(0,), (1,)],
        )
        self.assertEqual(
            self._rows(
                "SELECT title, confidence FROM promotions WHERE run_id = ?",
                (result.run_id,),
            ),
            [("Apples on sale", 0.94)],
        )
        review_rows = self._rows(
            "SELECT status, validation_errors FROM promotion_review_queue WHERE run_id = ?",
            (result.run_id,),
        )
        self.assertCountEqual(
            review_rows,
            [
                ("pending", json.dumps(["confidence 0.400 is below 0.750"])),
                ("pending", json.dumps(["valid_from must be an ISO date (YYYY-MM-DD)"])),
            ],
        )

    def test_failed_run_records_each_attempt(self):
        worker = project.FlyerIngestionWorker(
            self.database_path,
            _SequenceModel([RuntimeError("model unavailable")] * 2),
            max_attempts=2,
            retry_delay_seconds=0,
            pdf_fetcher=lambda _: b"%PDF-test",
            sleeper=lambda _: None,
        )

        with self.assertRaises(project.IngestionRunError) as raised:
            worker.ingest("https://flyers.example/flyer.pdf")

        error = raised.exception
        self.assertEqual(error.attempts, 2)
        self.assertEqual(error.code, project.ERROR_MODEL)
        self.assertEqual(
            self._rows(
                "SELECT status, attempts, error_code, error FROM ingestion_runs WHERE id = ?",
                (error.run_id,),
            ),
            [("failed", 2, project.ERROR_MODEL, "model unavailable")],
        )
        self.assertEqual(
            self._rows(
                "SELECT error_code, count(*) FROM ingestion_run_attempts WHERE run_id = ? GROUP BY error_code",
                (error.run_id,),
            ),
            [(project.ERROR_MODEL, 2)],
        )

    def test_fetch_and_invalid_model_output_fail_with_distinct_codes(self):
        def fail_fetcher(url):
            del url
            raise RuntimeError("network down")

        cases = [
            (
                fail_fetcher,
                _SequenceModel([[]]),
                project.ERROR_FETCH,
            ),
            (
                lambda _: b"%PDF-test",
                _SequenceModel(["not a sequence of promotions"]),
                project.ERROR_MODEL_OUTPUT,
            ),
        ]
        for pdf_fetcher, model, expected_code in cases:
            with self.subTest(expected_code=expected_code):
                worker = project.FlyerIngestionWorker(
                    self.database_path,
                    model,
                    max_attempts=1,
                    retry_delay_seconds=0,
                    pdf_fetcher=pdf_fetcher,
                    sleeper=lambda _: None,
                )
                with self.assertRaises(project.IngestionRunError) as raised:
                    worker.ingest("https://flyers.example/flyer.pdf")
                self.assertEqual(raised.exception.code, expected_code)
                self.assertIn(f"[{expected_code}]", str(raised.exception))

    def test_database_open_failure_has_persistence_code(self):
        worker = project.FlyerIngestionWorker(
            str(Path(self.temp_dir.name) / "missing" / "worker.sqlite"),
            _SequenceModel([[]]),
            max_attempts=1,
        )
        with self.assertRaises(project.IngestionRunError) as raised:
            worker.ingest("https://flyers.example/flyer.pdf")
        self.assertEqual(raised.exception.code, project.ERROR_PERSISTENCE)
        self.assertEqual(raised.exception.attempts, 0)

    def test_retry_delay_failure_updates_attempt_error_code(self):
        def fail_sleep(delay):
            del delay
            raise RuntimeError("sleep interrupted")

        worker = project.FlyerIngestionWorker(
            self.database_path,
            _SequenceModel([RuntimeError("temporary model failure")]),
            max_attempts=2,
            retry_delay_seconds=1,
            pdf_fetcher=lambda _: b"%PDF-test",
            sleeper=fail_sleep,
        )
        with self.assertRaises(project.IngestionRunError) as raised:
            worker.ingest("https://flyers.example/flyer.pdf")
        self.assertEqual(raised.exception.code, project.ERROR_RETRY)
        self.assertEqual(
            self._rows(
                "SELECT error_code, error FROM ingestion_run_attempts WHERE run_id = ?",
                (raised.exception.run_id,),
            ),
            [(project.ERROR_RETRY, "sleep interrupted")],
        )

    def test_invalid_candidate_values_are_routed_to_review(self):
        normalized, errors = project._validate_candidate(
            {
                "title": "  ",
                "valid_from": "2026-04-02",
                "valid_to": "2026-04-01",
                "confidence": float("nan"),
            },
            min_confidence=0.75,
        )

        self.assertIsNone(normalized["confidence"])
        self.assertTrue(any("title is required" in error for error in errors))
        self.assertTrue(any("must not be after" in error for error in errors))
        self.assertTrue(any("confidence must be a number" in error for error in errors))

    def test_incomplete_or_out_of_range_coordinates_are_rejected(self):
        incomplete, incomplete_errors = project._validate_candidate(
            {"title": "Deal", "confidence": 0.9, "latitude": 51.5},
            min_confidence=0.75,
        )
        out_of_range, coordinate_errors = project._validate_candidate(
            {
                "title": "Deal",
                "confidence": 0.9,
                "latitude": 91,
                "longitude": 181,
            },
            min_confidence=0.75,
        )

        self.assertTrue(
            any("latitude and longitude must both be provided" in error
                for error in incomplete_errors)
        )
        self.assertIsNone(incomplete["longitude"])
        self.assertTrue(any("latitude must be between" in error for error in coordinate_errors))
        self.assertTrue(any("longitude must be between" in error for error in coordinate_errors))
        self.assertIsNone(out_of_range["latitude"])
        self.assertIsNone(out_of_range["longitude"])

    def test_unrepresentably_large_candidate_numbers_are_reviewed_not_raised(self):
        normalized, errors = project._validate_candidate(
            {
                "title": "Deal",
                "confidence": 10**10000,
                "latitude": 10**10000,
                "longitude": 0,
            },
            min_confidence=0.75,
        )

        self.assertIsNone(normalized["confidence"])
        self.assertIsNone(normalized["latitude"])
        self.assertTrue(any("confidence must be a number" in error for error in errors))
        self.assertTrue(any("latitude must be a finite number" in error for error in errors))

    def test_watchlist_registration_errors_have_a_stable_code(self):
        with self.assertRaises(project.WatchlistInputError) as raised:
            project.register_watchlist_user(
                self.database_path, "invalid", ["deal"], 10**10000, 0, 1, "token"
            )

        self.assertEqual(raised.exception.code, project.ERROR_WATCHLIST_INPUT)
        self.assertIn(f"[{project.ERROR_WATCHLIST_INPUT}]", str(raised.exception))

    def test_watchword_and_radius_both_must_match(self):
        project.register_watchlist_user(
            self.database_path, "near", [" APPLES ", "apples"], 10, 20, 0, "near-token"
        )
        project.register_watchlist_user(
            self.database_path,
            "outside",
            ["apple"],
            10.01,
            20,
            0.1,
            "outside-token",
        )
        project.register_watchlist_user(
            self.database_path,
            "wrong-word",
            ["oranges"],
            10,
            20,
            1,
            "wrong-token",
        )
        sent = []
        worker = project.FlyerIngestionWorker(
            self.database_path,
            _SequenceModel(
                [
                    [
                        {
                            "title": "Fresh Apples today",
                            "confidence": 0.95,
                            "latitude": 10,
                            "longitude": 20,
                        }
                    ]
                ]
            ),
            max_attempts=1,
            pdf_fetcher=lambda _: b"%PDF-test",
            push_sender=lambda token, payload: sent.append((token, payload)),
        )

        worker.ingest("https://flyers.example/flyer.pdf")

        self.assertEqual([token for token, _ in sent], ["near-token"])
        self.assertEqual(
            self._rows(
                "SELECT user_id, status FROM push_notifications ORDER BY user_id"
            ),
            [("near", "sent")],
        )

    def test_radius_boundary_is_inclusive(self):
        radius = project._distance_km(0, 0, 0, 0.01)
        project.register_watchlist_user(
            self.database_path, "boundary", ["coffee"], 0, 0, radius, "token"
        )
        sent = []
        worker = project.FlyerIngestionWorker(
            self.database_path,
            _SequenceModel(
                [
                    [
                        {
                            "title": "Coffee promotion",
                            "confidence": 0.9,
                            "latitude": 0,
                            "longitude": 0.01,
                        }
                    ]
                ]
            ),
            max_attempts=1,
            pdf_fetcher=lambda _: b"%PDF-test",
            push_sender=lambda token, payload: sent.append((token, payload)),
        )

        worker.ingest("https://flyers.example/flyer.pdf")

        self.assertEqual(len(sent), 1)

    def test_user_receives_at_most_one_push_per_utc_day(self):
        project.register_watchlist_user(
            self.database_path, "daily", ["tea"], 40, -74, 5, "daily-token"
        )
        sent = []
        worker = project.FlyerIngestionWorker(
            self.database_path,
            _SequenceModel(
                [
                    [
                        {
                            "title": "Tea deal one",
                            "confidence": 0.9,
                            "latitude": 40,
                            "longitude": -74,
                        },
                        {
                            "title": "Tea deal two",
                            "confidence": 0.9,
                            "latitude": 40,
                            "longitude": -74,
                        },
                    ]
                ]
            ),
            max_attempts=1,
            pdf_fetcher=lambda _: b"%PDF-test",
            push_sender=lambda token, payload: sent.append((token, payload)),
        )

        result = worker.ingest("https://flyers.example/flyer.pdf")

        self.assertEqual(result.promotions_created, 2)
        self.assertEqual(len(sent), 1)
        self.assertEqual(
            self._rows(
                "SELECT user_id, status FROM push_notifications"
            ),
            [("daily", "sent")],
        )

    def test_delayed_queue_does_not_send_twice_on_the_delivery_day(self):
        project.register_watchlist_user(
            self.database_path, "delayed", ["soup"], 0, 0, 1, "token"
        )
        worker = project.FlyerIngestionWorker(
            self.database_path,
            _SequenceModel(
                [
                    [
                        {
                            "title": "Soup deal one",
                            "confidence": 0.9,
                            "latitude": 0,
                            "longitude": 0,
                        }
                    ],
                    [
                        {
                            "title": "Soup deal two",
                            "confidence": 0.9,
                            "latitude": 0,
                            "longitude": 0,
                        }
                    ],
                ]
            ),
            max_attempts=1,
            pdf_fetcher=lambda _: b"%PDF-test",
        )
        worker.ingest("https://flyers.example/first.pdf")
        with sqlite3.connect(self.database_path) as connection:
            connection.execute(
                "UPDATE push_notifications SET notification_date = '2000-01-01'"
            )
        worker.ingest("https://flyers.example/second.pdf")
        sent = []

        self.assertEqual(
            project.dispatch_pending_notifications(
                self.database_path,
                lambda token, payload: sent.append((token, payload)),
            ),
            1,
        )
        self.assertEqual(len(sent), 1)
        self.assertCountEqual(
            self._rows(
                "SELECT status, error_code FROM push_notifications"
            ),
            [
                ("sent", None),
                ("failed", project.ERROR_DAILY_PUSH_LIMIT),
            ],
        )

    def test_failed_push_is_logged_and_not_retried_that_day(self):
        project.register_watchlist_user(
            self.database_path, "failed", ["bread"], 0, 0, 2, "token"
        )
        calls = []

        def fail_sender(token, payload):
            calls.append((token, payload))
            raise RuntimeError("provider unavailable")

        worker = project.FlyerIngestionWorker(
            self.database_path,
            _SequenceModel(
                [
                    [
                        {
                            "title": "Bread special",
                            "confidence": 0.9,
                            "latitude": 0,
                            "longitude": 0,
                        }
                    ],
                    [
                        {
                            "title": "Another bread special",
                            "confidence": 0.9,
                            "latitude": 0,
                            "longitude": 0,
                        }
                    ],
                ]
            ),
            max_attempts=1,
            pdf_fetcher=lambda _: b"%PDF-test",
            push_sender=fail_sender,
        )

        with self.assertLogs("project", level="ERROR") as logged:
            first_result = worker.ingest("https://flyers.example/first.pdf")
        second_result = worker.ingest("https://flyers.example/second.pdf")

        self.assertEqual(first_result.promotions_created, 1)
        self.assertEqual(second_result.promotions_created, 1)
        self.assertEqual(len(calls), 1)
        self.assertIn(project.ERROR_PUSH_DELIVERY, logged.output[0])
        self.assertEqual(
            self._rows(
                "SELECT status, error_code, error FROM push_notifications"
            ),
            [("failed", project.ERROR_PUSH_DELIVERY, "provider unavailable")],
        )

    def test_fetch_pdf_accepts_pdf_and_rejects_non_pdf_and_oversize(self):
        class FakeResponse(io.BytesIO):
            status = 200

        fake_socket = unittest.mock.Mock()
        with patch.object(
            project, "_validate_public_http_url", return_value="93.184.216.34"
        ):
            with patch.object(
                project.socket, "create_connection", return_value=unittest.mock.Mock()
            ) as create_connection:
                with patch.object(project.ssl, "create_default_context") as tls_context:
                    tls_context.return_value.wrap_socket.return_value = fake_socket
                    with patch.object(
                        project.http.client, "HTTPConnection"
                    ) as http_connection:
                        http_connection.return_value.getresponse.return_value = FakeResponse(
                            b"%PDF-content"
                        )
                        self.assertEqual(
                            project.fetch_pdf(
                                "https://flyers.example/flyer.pdf?edition=1"
                            ),
                            b"%PDF-content",
                        )
                        create_connection.assert_called_once_with(
                            ("93.184.216.34", 443), timeout=20.0
                        )
                        tls_context.return_value.wrap_socket.assert_called_once_with(
                            create_connection.return_value, server_hostname="flyers.example"
                        )
                        http_connection.return_value.request.assert_called_once_with(
                            "GET",
                            "/flyer.pdf?edition=1",
                            headers={"Accept": "application/pdf"},
                        )

                        http_connection.return_value.getresponse.return_value = FakeResponse(
                            b"not a PDF"
                        )
                        with self.assertRaisesRegex(ValueError, "not a PDF"):
                            project.fetch_pdf("https://flyers.example/flyer.pdf")

                        http_connection.return_value.getresponse.return_value = FakeResponse(
                            b"%PDF-too-large"
                        )
                        with self.assertRaisesRegex(ValueError, "exceeds"):
                            project.fetch_pdf(
                                "https://flyers.example/flyer.pdf", max_bytes=5
                            )

                        response = FakeResponse(b"redirect")
                        response.status = 302
                        http_connection.return_value.getresponse.return_value = response
                        with self.assertRaisesRegex(RuntimeError, "HTTP status 302"):
                            project.fetch_pdf("https://flyers.example/flyer.pdf")

    def test_private_address_is_rejected(self):
        private_result = [
            (
                2,
                1,
                6,
                "",
                ("127.0.0.1", 443),
            )
        ]
        with patch.object(project.socket, "getaddrinfo", return_value=private_result):
            with self.assertRaisesRegex(ValueError, "public IP"):
                project._validate_public_http_url("https://flyers.example/flyer.pdf")

    def test_fetch_pdf_downloads_from_the_pinned_address(self):
        class FlyerHandler(BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Length", str(len(b"%PDF-live")))
                self.end_headers()
                self.wfile.write(b"%PDF-live")

            def log_message(self, format_string, *args):
                del format_string, args

        server = ThreadingHTTPServer(("127.0.0.1", 0), FlyerHandler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            url = f"http://flyers.example:{server.server_port}/flyer.pdf"
            with patch.object(
                project, "_validate_public_http_url", return_value="127.0.0.1"
            ):
                try:
                    fetched = project.fetch_pdf(url)
                except RuntimeError as exc:
                    if not isinstance(exc.__cause__, PermissionError):
                        raise
                    client_sock, server_sock = socket.socketpair()

                    def _serve_one():
                        try:
                            FlyerHandler(server_sock, ("127.0.0.1", 0), server)
                        finally:
                            server_sock.close()

                    handler_thread = threading.Thread(target=_serve_one, daemon=True)
                    handler_thread.start()
                    try:
                        with patch.object(
                            project.socket,
                            "create_connection",
                            return_value=client_sock,
                        ):
                            fetched = project.fetch_pdf(url)
                    finally:
                        handler_thread.join(timeout=2)
                self.assertEqual(fetched, b"%PDF-live")
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == "__main__":
    unittest.main()
