#!/usr/bin/env python3
"""Standalone entry point for the PromoMap ingestion worker."""

from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))

from promo_ingest.cli import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main())
