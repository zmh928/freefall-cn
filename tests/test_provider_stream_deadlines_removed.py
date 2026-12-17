"""The planner loop must not impose short response deadlines on slow relays."""

import asyncio

from freefall.decide.fake import FakeDecider
from test_brain import _clicks, _live


class SlowPlanner:
    name = "custom:simulated"
    supports_images = True
    supports_audio_in = False
    max_output_tokens = 384
    # Regression sentinels: the brain must not enforce these old optional
    # provider properties, even if a provider still happens to expose them.
    first_text_timeout_s = 0.001
    first_command_timeout_s = 0.001
    stream_idle_timeout_s = 0.001
    max_response_timeout_s = 0.001

    def __init__(self):
        self.calls = 0

    async def stream(self, messages, **kwargs):
        self.calls += 1
        await asyncio.sleep(0.02)  # longer than every old deadline
        yield "wait 10\n"
        await asyncio.sleep(0.02)  # idle gap after the first command
        yield 'done "Finished the task."\n'


def test_slow_stream_can_finish_without_short_deadline_or_replaying_action():
    brain, _, backend, _ = _live(
        "",
        decider=FakeDecider({"risk": 0, "step_done": 0.99}),
        max_turns=1,
        early_done_threshold=None,
        verify_done=False,
    )
    planner = SlowPlanner()
    brain.provider = planner

    result = asyncio.run(brain.run("do the task"))

    assert result.status == "done"
    assert planner.calls == 1
    assert _clicks(backend) == 0
