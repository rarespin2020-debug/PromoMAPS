"""Stable error codes for the ingestion worker."""

from __future__ import annotations


class IngestError(RuntimeError):
    """A bounded ingestion failure with a stable, user-facing error code."""

    def __init__(
        self, code: str, message: str, *, retryable: bool = False
    ) -> None:
        super().__init__(f"[{code}] {message}")
        self.code = code
        self.message = message
        self.retryable = retryable
