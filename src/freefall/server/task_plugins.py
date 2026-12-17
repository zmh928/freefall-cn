"""Registration point for optional task verifiers.

The core session should not know which applications have adapters. A plugin is
allowed to add evidence checks for a recognized task, but it never bypasses
the generic planner, safety gate, or command acknowledgement path.
"""

from __future__ import annotations

from collections.abc import Callable
from typing import Any

from . import zh_completion

VerifierConfigurer = Callable[[Any, Any, str, Any], None]
_CONFIGURERS: list[VerifierConfigurer] = [zh_completion.configure]


def register(configurer: VerifierConfigurer) -> None:
    """Register an optional task verifier without changing the session core."""

    if configurer not in _CONFIGURERS:
        _CONFIGURERS.append(configurer)


def configure(session: Any, brain: Any, text: str, previous_media: Any = None) -> None:
    """Configure the first matching optional verifier for this user task."""

    for configurer in _CONFIGURERS:
        configurer(session, brain, text, previous_media)
        if getattr(brain, "verifier", None) is not None:
            return
