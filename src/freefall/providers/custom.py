"""An isolated planner route for the Mac app's selected API gateway.

Never change the OpenAI or Anthropic configuration: speech, Live and the
safety checker can use those independently in the same brain process.
"""

from __future__ import annotations

import asyncio
import io
import json
import os
import random
import re
import sys
from urllib.parse import urlsplit

import httpx

from ..commands import Command, parse_line
from ..config import Config, _is_loopback
from ._http import aclose_all
from .anthropic import AnthropicProvider
from .base import Frame, Message, Provider, ProviderError
from .custom_errors import RelayError, relay_error
from .openai_compatible import OpenAICompatibleProvider
from .openai_responses import OpenAIResponses

CUSTOM_MAX_OUTPUT_TOKENS = 384


class CustomResponses(OpenAIResponses):
    def __init__(self, model, *, api_key=None, base_url=""):
        super().__init__(model, api_key=api_key, base_url=base_url)
        self.reasoning_effort = "low"

    def _http_error(self, status, host, body, retry_after=None):
        try:
            data = json.loads(body[:65536])
        except (ValueError, RecursionError):
            data = {}
        return relay_error(data if isinstance(data, dict) else {}, status)

    def _event_error(self, event):
        # Some gateways wrap a failed response in a completion event.
        response = event.get("response")
        if event.get("type") == "response.completed" and isinstance(response, dict):
            if response.get("error") or response.get("status") in ("failed", "incomplete", "cancelled"):
                return relay_error(event)
        if event.get("type") in (
            "error",
            "response.failed",
            "response.error",
            "response.incomplete",
            "response.refusal.done",
        ) or event.get("error"):
            return relay_error(event)
        return None

    async def stream(self, messages, *, images=(), tools=(), max_tokens=800):
        # Some gateways implement the Responses wire shape but reject the
        # optional reasoning hint. Retry only this explicit, pre-output 400;
        # never restart a stream after it has yielded content.
        saw_text = False
        try:
            async for text in super().stream(messages, images=images, tools=tools, max_tokens=max_tokens):
                saw_text = saw_text or bool(text and str(text).strip())
                yield text
            return
        except RelayError as exc:
            # Never restart a turn once any content has reached the planner:
            # even an error-looking final event cannot prove that no command
            # was already streamed and dispatched.
            if saw_text or not exc.unsupported_reasoning or exc.relay_status != 400:
                raise
        self.reasoning_effort = None
        async for text in super().stream(messages, images=images, tools=tools, max_tokens=max_tokens):
            yield text


class CustomChat(OpenAICompatibleProvider):
    async def stream(self, messages, *, images=(), tools=(), max_tokens=800):
        # Backwards-compatible fallback for OpenAI-shaped relays that do not
        # support the standard reasoning_effort field. An HTTP 400 happens
        # before any command text can be delivered, so the second request
        # cannot duplicate an action.
        saw_text = False
        try:
            async for text in super().stream(messages, images=images, tools=tools, max_tokens=max_tokens):
                saw_text = saw_text or bool(text and str(text).strip())
                yield text
            return
        except ProviderError as exc:
            detail = str(exc).lower()
            unsupported = any(
                word in detail for word in ("unsupported", "not supported", "unknown", "unrecognized", "invalid")
            )
            # The retry is safe only when the relay rejected the optional field
            # before streaming any content. Never duplicate a partial plan.
            if saw_text or exc.status != 400 or "reasoning" not in detail or not unsupported:
                raise
        self.reasoning_effort = ""
        async for text in super().stream(messages, images=images, tools=tools, max_tokens=max_tokens):
            yield text


def create(model: str, config: Config) -> Provider:
    # The app supplies exactly one profile. Never fall back to an official key,
    # even for Responses, whose adapter otherwise looks in OPENAI_API_KEY.
    key = os.environ.get("FREEFALL_CUSTOM_API_KEY", "").strip()
    base = config.base_url("custom")
    protocol = os.environ.get("FREEFALL_CUSTOM_FORMAT")
    if not key or not key.isascii() or not key.isprintable():
        raise ValueError("自定义模型缺少有效的 API 密钥。")
    if not base:
        raise ValueError("自定义模型缺少基础地址。")
    url = urlsplit(base)
    if any(c in base for c in "?#\\") or (url.scheme == "http" and not _is_loopback(url.hostname)):
        raise ValueError("自定义接口需要安全的基础地址。")
    provider: Provider
    if protocol == "chat":
        provider = CustomChat(model, key, base, vendor="custom", reasoning_effort="low")
    elif protocol == "responses":
        provider = CustomResponses(model, api_key=key, base_url=base)
    elif protocol == "messages":
        provider = AnthropicProvider(model, key, base)
    else:
        raise ValueError("请选择自定义模型的接口格式。")
    provider.name = f"custom:{model}"
    # Bound generation size for interactive control without imposing a short
    # deadline on a potentially slow relay or model.
    provider.max_output_tokens = CUSTOM_MAX_OUTPUT_TOKENS
    return provider


def _challenge() -> tuple[Frame, str]:
    """Two random swatches, never a screen capture. The answer is not in the prompt."""
    from PIL import Image

    left, right = random.sample(["red", "blue", "yellow", "green", "black", "white"], 2)
    image = Image.new("RGB", (256, 128), left)
    image.paste(right, (128, 0, 256, 128))
    buf = io.BytesIO()
    image.save(buf, "JPEG")
    return Frame(buf.getvalue(), 256, 128, 0), f"{left} {right}"


async def probe(model: str) -> str:
    """Exercise the same image/SSE adapter and command parser without executing anything.

    Only fixed status codes cross the app boundary, even for a gateway that
    echoes secrets in error bodies or returns arbitrary text instead of SSE.
    """
    frame, expected = _challenge()
    messages = [
        Message("system", 'Reply with exactly one command: done "LEFT RIGHT". No other text.'),
        Message("user", "Replace LEFT and RIGHT with the left and right colors of the image in lowercase English."),
    ]
    try:
        provider = create(model, Config())
        output = ""
        async with asyncio.timeout(35):
            async for text in provider.stream(messages, images=[frame], max_tokens=256):
                output += text
                if len(output) > 2048:
                    return "command"
        if not output.strip():
            return "stream"
        command = parse_line(output.strip()) if len(output.strip().splitlines()) == 1 else None
        if not isinstance(command, Command) or command.verb != "done":
            return "command"
        return "ok" if command.args["text"].strip().lower() == expected else "vision"
    except (TimeoutError, httpx.TimeoutException):
        return "timeout"
    except httpx.HTTPError:
        return "network"
    except RelayError as exc:
        return f"http:{exc.relay_status}" if exc.relay_status is not None else f"relay:{exc.category}"
    except ProviderError as exc:
        status = re.match(r"HTTP (\d{3}) ", str(exc))
        return f"http:{status[1]}" if status else "stream"
    except (ValueError, TypeError, AttributeError, KeyError):
        return "invalid"
    finally:
        await aclose_all()


if __name__ == "__main__":
    print(asyncio.run(probe(sys.argv[1])))
