"""Plugin hook for chain-specific adapters.

Adapters are registered by name and always receive the shared PoliteClient,
so they cannot bypass robots.txt, rate limits, or the User-Agent policy.
"""

from __future__ import annotations

import importlib.util
from pathlib import Path
from types import ModuleType
from typing import Any, Callable

from .client import PoliteClient
from .config import ChainConfig, SourceConfig
from .errors import IngestError
from .models import Promotion, Store

Adapter = Callable[
    [PoliteClient, ChainConfig, SourceConfig],
    tuple[list[Store], list[Promotion]],
]

_REGISTRY: dict[str, Adapter] = {}


def register(name: str, adapter: Adapter) -> None:
    _REGISTRY[name] = adapter


def load_adapters(path: Path | None) -> None:
    """Load a Python file whose module calls register(name, function)."""
    if path is None or not path.exists():
        return
    spec = importlib.util.spec_from_file_location("promomap_user_adapters", path)
    if spec is None or spec.loader is None:
        raise IngestError("INGEST-400", "Cannot load adapter module.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    if not callable(getattr(module, "register", None)):
        raise IngestError("INGEST-400", "Adapter module must call register().")


def run_adapter(
    client: PoliteClient, chain: ChainConfig, source: SourceConfig
) -> tuple[list[Store], list[Promotion]]:
    name = str(source.options.get("name") or "")
    adapter = _REGISTRY.get(name)
    if adapter is None:
        raise IngestError("INGEST-404", f"Unknown adapter: {name}")
    result: Any = adapter(client, chain, source)
    if not isinstance(result, tuple) or len(result) != 2:
        raise IngestError("INGEST-500", f"Adapter {name} returned an invalid result.")
    return result


from .tv_ads import register_builtin_adapters  # noqa: E402

register_builtin_adapters(register)
