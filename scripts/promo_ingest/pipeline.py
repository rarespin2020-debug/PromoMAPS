"""Orchestration: source ladder, validation, per-chain reports, and sinks."""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from datetime import date
from pathlib import Path
from typing import Any

from . import adapters, embedded, flyer, jsonld, osm
from .client import PoliteClient, user_agent_from_config
from .config import ChainConfig, Config, load_config
from .errors import IngestError
from .models import ChainReport, Promotion, SourceResult, Store
from .sinks import SupabaseSink
from .validate import valid_store, validate_promotion


def _run_source(
    client: PoliteClient,
    chain: ChainConfig,
    source,
    config: Config,
    spent_eur: list[float] | None = None,
) -> SourceResult:
    result = SourceResult(source_key=source.key)
    before_spend = spent_eur[0] if spent_eur is not None else 0.0
    if source.kind == "osm":
        result.stores = osm.fetch_stores(client, chain, source, config.bbox)
    elif source.kind == "jsonld":
        result.stores, result.promotions = jsonld.fetch_jsonld(client, chain, source)
    elif source.kind in ("embedded_json", "json_endpoint"):
        result.stores, result.promotions = embedded.fetch_mapped(client, chain, source)
    elif source.kind == "flyer":
        local_spend = spent_eur if spent_eur is not None else [0.0]
        try:
            result.stores, result.promotions = flyer.fetch_flyer(
                client,
                chain,
                source,
                config.state_file,
                max_eur=config.max_eur_per_run,
                spent_eur=local_spend,
            )
        finally:
            result.model_spend_eur = max(0.0, local_spend[0] - before_spend)
    elif source.kind == "adapter":
        result.stores, result.promotions = adapters.run_adapter(client, chain, source)
    return result


def run_chain(
    chain: ChainConfig,
    config: Config,
    client: PoliteClient,
    *,
    dry_run: bool,
    sink: SupabaseSink | None,
    today: date | None = None,
    schedule_only: bool = False,
    spent_eur: list[float] | None = None,
) -> ChainReport:
    report = ChainReport(chain_slug=chain.slug)
    if not chain.permitted(today):
        report.errors.append("INGEST-403: permission.basis or review is missing/expired")
        return report

    effective_today = today or date.today()
    chain_spend = spent_eur if spent_eur is not None else [0.0]
    start_spend = chain_spend[0]
    stores: list[Store] = []
    promotions: list[Promotion] = []
    enabled_sources = [
        source
        for source in chain.sources
        if source.enabled
        and (
            not schedule_only
            or source.kind != "flyer"
            or chain.resolved_flyer_weekday() == effective_today.weekday()
        )
    ]

    def _execute_source(source) -> SourceResult:
        result = SourceResult(source_key=source.key)
        local_spend = [chain_spend[0]]
        try:
            result = _run_source(client, chain, source, config, spent_eur=local_spend)
        except IngestError as error:
            if error.code == "INGEST-403":
                result.blocked_by_robots = True
            result.errors.append(str(error))
            result.model_spend_eur = max(0.0, local_spend[0] - chain_spend[0])
        return result

    if len(enabled_sources) > 1:
        with ThreadPoolExecutor(max_workers=min(4, len(enabled_sources))) as pool:
            source_results = list(pool.map(_execute_source, enabled_sources))
    else:
        source_results = [_execute_source(s) for s in enabled_sources]

    for result in source_results:
        stores.extend(result.stores)
        promotions.extend(result.promotions)
        if result.blocked_by_robots:
            report.blocked_by_robots += 1
        report.errors.extend(result.errors)
        report.model_spend_eur += result.model_spend_eur
        chain_spend[0] = start_spend + report.model_spend_eur

    report.found = len(promotions)
    accepted_stores: list[Store] = []
    seen_stores: set[str] = set()
    for store in stores:
        if not valid_store(store, config.bbox):
            report.increment(report.dropped, "outside_area_or_null_island")
            continue
        if store.source_key in seen_stores:
            continue
        seen_stores.add(store.source_key)
        accepted_stores.append(store)

    accepted: list[Promotion] = []
    store_keys = {store.source_key for store in accepted_stores}
    store_names = {store.name.strip().lower(): store.source_key for store in accepted_stores}
    dropped_store_names = {
        store.source_key: store.name for store in stores if not valid_store(store, config.bbox)
    }
    for promotion in promotions:
        if promotion.store_key and promotion.store_key not in store_keys:
            resolved_name = (dropped_store_names.get(promotion.store_key) or "").strip().lower()
            matched_key = store_names.get(resolved_name)
            if matched_key is not None:
                # Re-attach to a real store in the area; never widen to the chain.
                promotion.store_key = matched_key
        if promotion.scope == "store" and promotion.store_key and promotion.store_key not in store_keys:
            report.increment(report.dropped, "unknown_store")
            continue
        status, reasons = validate_promotion(
            promotion,
            today=today,
            allowed_currencies=config.allowed_currencies,
            max_age_days=config.max_age_days,
        )
        promotion.status, promotion.reasons = status, reasons
        if status == "reject":
            for reason in reasons:
                report.increment(report.rejected, reason)
            continue
        elif status == "review":
            for reason in reasons:
                report.increment(report.rejected, reason)
            report.review += 1
        else:
            report.auto_published += 1
        accepted.append(promotion)

    # Observability alert checks (zero results or >50% drop vs previous run).
    state = flyer.load_state(config.state_file)
    prev_counts = state.get("previous_found_by_chain")
    if not isinstance(prev_counts, dict):
        prev_counts = {}
    prev_found = prev_counts.get(chain.slug)
    if report.found == 0:
        report.alerts.append("ALERT-ZERO-RESULTS: chain returned 0 promotions")
    elif isinstance(prev_found, int) and prev_found > 0 and report.found < (prev_found * 0.5):
        report.alerts.append(
            f"ALERT-DROP-50PCT: found {report.found} promotions vs {prev_found} in previous run"
        )
    prev_counts[chain.slug] = report.found
    state["previous_found_by_chain"] = prev_counts
    try:
        flyer.save_state(config.state_file, state)
    except OSError:
        pass

    if dry_run:
        report.written = len([p for p in accepted if p.status == "active"])
        return report
    if sink is None:
        raise IngestError("INGEST-400", "A sink is required for a non-dry run.")

    try:
        import uuid

        run_id = str(uuid.uuid4())
        sink.record_run(chain.slug, "running", report.to_dict(), run_id=run_id)
        report.stores_written = sink.upsert_stores(chain, accepted_stores)
        store_ids = sink.lookup_store_ids(
            chain, [store.source_key for store in accepted_stores]
        )
        summary = sink.upsert_promotions(chain, accepted, store_ids, run_id=run_id)
        report.written = summary.get("written", 0)
        report.updated = summary.get("updated", 0)
        for reason in ("rejected", "expired", "unknown_store"):
            key = f"skipped_{reason}"
            count = summary.get(key, 0)
            if count:
                report.dropped[key] = report.dropped.get(key, 0) + count
        report.run_id = run_id  # type: ignore[attr-defined]
    except IngestError as error:
        report.errors.append(str(error))
    return report


def run(
    config_path: Path,
    *,
    dry_run: bool,
    adapter_file: Path | None = None,
    schedule_only: bool = False,
) -> dict[str, Any]:
    config = load_config(config_path)
    adapters.load_adapters(adapter_file)
    client = PoliteClient(user_agent=user_agent_from_config(config.user_agent_contact))
    sink = None if dry_run else SupabaseSink(client, config.supabase_url)
    reports = []
    spent_eur = [0.0]
    for chain in config.chains:
        report = run_chain(
            chain,
            config,
            client,
            dry_run=dry_run,
            sink=sink,
            schedule_only=schedule_only,
            spent_eur=spent_eur,
        )
        reports.append(report.to_dict())
        if sink is not None:
            try:
                sink.record_run(
                    chain.slug,
                    "partial" if report.errors else "succeeded",
                    report.to_dict(),
                    run_id=report.run_id,
                )
            except IngestError as error:
                report.errors.append(f"INGEST-502: run report failed: {error}")
    next_demand_areas: list[dict[str, Any]] = []
    if not dry_run and sink is not None:
        try:
            sink.expire_stale()
        except IngestError as error:
            reports.append({"expire_error": str(error)})
        try:
            next_demand_areas = sink.top_demand_areas(limit=5)
        except IngestError:
            next_demand_areas = []
    return {
        "area": config.area_name,
        "dry_run": dry_run,
        "model_spend_eur": round(spent_eur[0], 4),
        "max_eur_per_run": config.max_eur_per_run,
        "next_demand_areas": next_demand_areas,
        "chains": reports,
    }
