"""Generic task-verification contracts used by the session bridge.

The planner is deliberately app-agnostic.  A verifier is an optional adapter
for a task that needs evidence beyond a command acknowledgement (for example,
confirming that a media player changed state).  Keeping this contract here
prevents application-specific rules from leaking into the generic brain loop.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Protocol, runtime_checkable

from ..capture.ring import shows_after
from ..types import Frame


@dataclass
class ActionEvidence:
    """The frame and timestamps belonging to one acknowledged action."""

    before: Frame | None = None
    posted: float | None = None
    client_t: float | None = None

    def clear(self) -> None:
        self.before = None
        self.posted = None
        self.client_t = None

    def is_fresh(self, frame: Frame | None) -> bool:
        """Return whether *frame* is a changed frame captured after the action."""
        return (
            frame is not None
            and self.before is not None
            and frame.seq > self.before.seq
            and frame.jpeg != self.before.jpeg
            and self.posted is not None
            and shows_after(frame, self.posted, self.client_t)
        )


@runtime_checkable
class TaskVerifier(Protocol):
    """Optional lifecycle hooks for evidence-based task adapters.

    Hooks are scoped to one user task.  A verifier may refuse a command or hold
    a ``done`` claim while it gathers independent evidence, but it must never
    bypass the normal safety gate or post desktop input itself.
    """

    reason: str | None
    active: bool
    pending_claim: bool

    async def observe(self, brain: Any) -> None: ...

    async def block(self, brain: Any, cmd: Any) -> bool: ...

    def candidate(self, cmd: Any, frame: Frame) -> bool: ...

    def acted(self, cmd: Any, timing: Any, frame: Frame, client_t: float | None) -> None: ...

    async def verify(self, brain: Any, summary: str) -> float | None: ...

    def finalize(self, result: Any, session: Any) -> None: ...


def has_pending_claim(verifier: TaskVerifier | None) -> bool:
    """Whether a verifier has a captured frame waiting for final evidence."""

    return bool(verifier is not None and verifier.pending_claim)
