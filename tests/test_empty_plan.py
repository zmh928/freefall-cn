"""A stream can have valid events and still give the planner no text (#832)."""

import asyncio

import httpx
import pytest

from freefall.providers import _http
from freefall.providers.openai_compatible import OpenAICompatibleProvider
from test_brain import make

ROLE = 'data: {"choices":[{"delta":{"role":"assistant"}}]}\n\n'
BLANK = 'data: {"choices":[{"delta":{"content":" \\t\\n"}}]}\n\n'
COMMAND = 'data: {"choices":[{"delta":{"content":"done \\"ready\\""}}]}\n\n'
USAGE = 'data: {"choices":[],"usage":{"prompt_tokens":7}}\n\n'
EMPTY_AT_LIMIT = 'data: {"choices":[{"delta":{},"finish_reason":"length"}]}\n\n'
END = "data: [DONE]\n\n"


def plan(monkeypatch, bodies, *, stop=False):
    brain, _, backend, _ = make("", verify_done=False)
    brain.provider = OpenAICompatibleProvider("test", None, "https://example.invalid")
    requests = []
    if isinstance(bodies, str):
        bodies = [bodies]
    bodies = iter(bodies)

    def reply(request):
        requests.append(request)
        if stop:
            brain.killswitch.trigger("user stop")
        return httpx.Response(200, text=next(bodies), headers={"content-type": "text/event-stream"})

    async def run():
        async with httpx.AsyncClient(transport=httpx.MockTransport(reply)) as client:
            monkeypatch.setattr(_http, "client", lambda base_url: client)
            return await brain.run("read the label")

    result = asyncio.run(run())
    assert not backend.posted
    return result, requests, backend


@pytest.mark.parametrize("body", [END, USAGE, ROLE + END, BLANK + BLANK + END, EMPTY_AT_LIMIT])
def test_empty_plan_stops_after_one_safe_retry_without_executing_commands(monkeypatch, body):
    result, requests, backend = plan(monkeypatch, [body, body])
    assert len(requests) == 2
    assert result.status == "error" and result.failed_model == "openai-compatible:test"
    assert "the model returned no text after one retry" in result.error
    assert "this response contained no command lines" in result.error
    assert result.commands == 0
    assert not backend.posted


def test_text_can_follow_a_role_and_whitespace_and_end_with_usage(monkeypatch):
    result, requests, _ = plan(monkeypatch, ROLE + BLANK + COMMAND + USAGE + END)
    assert len(requests) == 1
    assert result.status == "done" and result.commands == 1 and result.summary == "ready"


def test_stopping_before_the_first_token_is_not_a_model_failure(monkeypatch):
    result, requests, _ = plan(monkeypatch, END, stop=True)
    assert len(requests) == 1
    assert result.status == "stopped" and result.summary == "user stop"
    assert not result.failed_model


def test_empty_stream_retries_once_then_executes_the_new_plan(monkeypatch):
    result, requests, _ = plan(monkeypatch, [END, COMMAND + END])
    assert len(requests) == 2
    assert result.status == "done" and result.commands == 1 and result.summary == "ready"
