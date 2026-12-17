"""The generic task-verifier contract is independent of any application plugin."""

from freefall.server.task_verifier import ActionEvidence, TaskVerifier
from freefall.types import Frame


def test_action_evidence_rejects_old_unchanged_and_pre_action_frames():
    before = Frame(b"before", 100, 80, 10.0, seq=4)
    evidence = ActionEvidence(before=before, posted=10.5)
    assert not evidence.is_fresh(None)
    assert not evidence.is_fresh(Frame(b"before", 100, 80, 11.0, seq=5))
    assert not evidence.is_fresh(Frame(b"after", 100, 80, 10.4, seq=5))
    assert evidence.is_fresh(Frame(b"after", 100, 80, 10.6, seq=5))


def test_action_evidence_uses_the_client_capture_clock_when_available():
    before = Frame(b"before", 100, 80, 20.0, seq=8, meta={"captured": 200.0})
    evidence = ActionEvidence(before=before, posted=20.5, client_t=200.0)
    assert not evidence.is_fresh(Frame(b"after", 100, 80, 20.6, seq=9, meta={"captured": 199.9}))
    assert evidence.is_fresh(Frame(b"after", 100, 80, 20.6, seq=9, meta={"captured": 200.1}))


def test_verifier_contract_has_no_application_name_in_the_core_surface():
    class Dummy:
        reason = None
        active = True
        pending_claim = False

        async def observe(self, brain): ...

        async def block(self, brain, cmd): ...

        def candidate(self, cmd, frame): ...

        def acted(self, cmd, timing, frame, client_t): ...

        async def verify(self, brain, summary): ...

        def finalize(self, result, session): ...

    assert isinstance(Dummy(), TaskVerifier)
