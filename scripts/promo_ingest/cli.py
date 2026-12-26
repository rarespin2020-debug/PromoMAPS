"""Command-line entry point for the PromoMap ingestion worker."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from .auto_actualise import sync_town_promotions
from .client import PoliteClient, user_agent_from_config
from .config import load_config
from .errors import IngestError
from .pipeline import run
from .sinks import SupabaseSink


def _check_robots(config_path: Path, urls: list[str]) -> int:
    config = load_config(config_path)
    client = PoliteClient(user_agent=user_agent_from_config(config.user_agent_contact))
    target_urls = list(urls)
    if not target_urls:
        for chain in config.chains:
            for source in chain.sources:
                if source.url not in target_urls:
                    target_urls.append(source.url)
    for url in target_urls:
        try:
            print(f"{'allowed' if client.allowed(url) else 'blocked'} {url}")
        except IngestError as error:
            print(f"blocked {url} ({error})")
    return 0


def _takedown_chain(config_path: Path, slug: str, *, dry_run: bool) -> int:
    config = load_config(config_path)
    matched = next((chain for chain in config.chains if chain.slug == slug), None)
    if matched is None:
        raise IngestError("INGEST-404", f"Chain {slug!r} not found in {config_path}")
    raw = json.loads(config_path.read_text(encoding="utf-8"))
    for item in raw.get("chains") or []:
        if isinstance(item, dict) and item.get("slug") == slug:
            item["enabled"] = False
    config_path.write_text(json.dumps(raw, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    result: dict[str, object] = {"chain_slug": slug, "chain_id": matched.chain_id, "enabled": False}
    if not dry_run:
        client = PoliteClient(user_agent=user_agent_from_config(config.user_agent_contact))
        sink = SupabaseSink(client, config.supabase_url)
        result["database"] = sink.takedown_chain(matched.chain_id)
    print(json.dumps(result, indent=2, ensure_ascii=False))
    return 0


def _rollback_run(
    config_path: Path, run_id: str, *, reason: str, dry_run: bool
) -> int:
    config = load_config(config_path)
    result: dict[str, object] = {
        "run_id": run_id,
        "reason": reason,
        "status": "rolled_back" if not dry_run else "dry_run",
    }
    if not dry_run:
        client = PoliteClient(user_agent=user_agent_from_config(config.user_agent_contact))
        sink = SupabaseSink(client, config.supabase_url)
        result["database"] = sink.rollback_run(run_id, reason=reason)
    print(json.dumps(result, indent=2, ensure_ascii=False))
    return 0


def _demand_areas(config_path: Path, *, limit: int, dry_run: bool) -> int:
    config = load_config(config_path)
    if dry_run:
        areas: list[dict[str, object]] = []
    else:
        client = PoliteClient(user_agent=user_agent_from_config(config.user_agent_contact))
        sink = SupabaseSink(client, config.supabase_url)
        areas = sink.top_demand_areas(limit=limit)
    print(json.dumps(areas, indent=2, ensure_ascii=False))
    return 0


def _auto_actualise(
    config_path: Path,
    *,
    max_age_days: int,
    output_path: Path | None,
    dry_run: bool,
) -> int:
    config = load_config(config_path)
    sink = None
    if not dry_run:
        client = PoliteClient(user_agent=user_agent_from_config(config.user_agent_contact))
        sink = SupabaseSink(client, config.supabase_url)
    summary = sync_town_promotions(
        output_path=output_path,
        max_age_days=max_age_days,
        sink=sink,
    )
    report = {k: v for k, v in summary.items() if k != "promotions"}
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="PromoMap polite ingestion worker")
    parser.add_argument("--config", type=Path, default=Path("sources.example.json"))
    parser.add_argument("--adapters", type=Path, default=None)
    subparsers = parser.add_subparsers(dest="command", required=True)
    run_parser = subparsers.add_parser("run", help="Run all configured chains")
    run_parser.add_argument("--dry-run", action="store_true")
    run_parser.add_argument(
        "--schedule",
        action="store_true",
        help="Run flyer sources only on their configured flyer_weekday",
    )
    robots_parser = subparsers.add_parser("check-robots", help="Check robots.txt for URLs")
    robots_parser.add_argument("urls", nargs="*")
    takedown_parser = subparsers.add_parser(
        "takedown", help="Disable a chain and expire its active promotions immediately"
    )
    takedown_parser.add_argument("slug", help="Chain slug to disable")
    takedown_parser.add_argument("--dry-run", action="store_true")
    rollback_parser = subparsers.add_parser(
        "rollback-run",
        help="Hide and expire all promotions tagged with a specific ingestion run_id",
    )
    rollback_parser.add_argument("run_id", help="Ingestion run UUID to roll back")
    rollback_parser.add_argument("--reason", default="manual_rollback")
    rollback_parser.add_argument("--dry-run", action="store_true")
    demand_parser = subparsers.add_parser(
        "demand-areas", help="List top uncovered demand cells to prioritize next"
    )
    demand_parser.add_argument("--limit", type=int, default=10)
    demand_parser.add_argument("--dry-run", action="store_true")
    actualise_parser = subparsers.add_parser(
        "auto-actualise",
        help="Verify town promotions (<7 days old), reject fake/expired sales, and sync catalog",
    )
    actualise_parser.add_argument("--max-age-days", type=int, default=7)
    actualise_parser.add_argument(
        "--output",
        type=Path,
        default=Path("mobile/assets/town_promotions.json"),
    )
    actualise_parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args(argv)

    try:
        if args.command == "check-robots":
            return _check_robots(args.config, args.urls)
        if args.command == "takedown":
            return _takedown_chain(args.config, args.slug, dry_run=args.dry_run)
        if args.command == "rollback-run":
            return _rollback_run(
                args.config,
                args.run_id,
                reason=args.reason,
                dry_run=args.dry_run,
            )
        if args.command == "demand-areas":
            return _demand_areas(args.config, limit=args.limit, dry_run=args.dry_run)
        if args.command == "auto-actualise":
            return _auto_actualise(
                args.config,
                max_age_days=args.max_age_days,
                output_path=args.output,
                dry_run=args.dry_run,
            )
        report = run(
            args.config,
            dry_run=args.dry_run,
            adapter_file=args.adapters,
            schedule_only=args.schedule,
        )
        print(json.dumps(report, indent=2, ensure_ascii=False))
        return 0
    except IngestError as error:
        print(str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
