"""Gateway contract: exercise the real adapters and a dry-run session, no live credentials."""

import asyncio
import json
from io import BytesIO

import httpx
import pytest
from brain_host import as_brain_host
from PIL import Image, ImageDraw
from test_firstrun import _send, _session

from freefall.cli import serve_notes
from freefall.config import Config
from freefall.providers import _http, custom, get_provider
from freefall.providers.base import Frame, Message, ProviderError
from freefall.server import zh_completion
from freefall.server.zh_app_open import CAPABILITY
from freefall.server.zh_completion import STATUS_CAPABILITY
from freefall.server.zh_playback import pause_visible

KEY = "synthetic-relay-token"
MODEL = "org/model:variant"
BASE = "https://relay.example/gateway/v1"
PATHS = {"chat": "/chat/completions", "responses": "/responses", "messages": "/messages"}


@pytest.fixture(autouse=True)
def gateway(monkeypatch):
    monkeypatch.setenv("FREEFALL_CUSTOM_API_KEY", KEY)
    monkeypatch.setenv("FREEFALL_CUSTOM_BASE_URL", BASE)
    monkeypatch.setenv("FREEFALL_CUSTOM_FORMAT", "responses")
    monkeypatch.setenv("OPENAI_API_KEY", "official-openai-key")
    monkeypatch.setenv("ANTHROPIC_API_KEY", "official-anthropic-key")
    # No socket can be opened by the HTTP adapters, even if routing is broken.
    client = httpx.AsyncClient
    seen = []

    def install(handler):
        def send(request):
            seen.append(request)
            return handler(request)

        monkeypatch.setattr(httpx, "AsyncClient", lambda **kw: client(transport=httpx.MockTransport(send), **kw))
        return seen

    return install


def stream(protocol, text, split_at=3):
    chunks = [text[:split_at], text[split_at:]]
    if protocol == "chat":
        events = [{"choices": [{"delta": {"content": part}}]} for part in chunks]
    elif protocol == "responses":
        events = [{"type": "response.output_text.delta", "delta": part} for part in chunks]
        events.append({"type": "response.completed", "response": {}})
    else:
        events = [{"type": "content_block_delta", "delta": {"type": "text_delta", "text": part}} for part in chunks]
        events.append({"type": "message_stop"})
    body = "".join(f"data: {json.dumps(event)}\n\n" for event in events) + "data: [DONE]\n\n"
    return httpx.Response(200, text=body, headers={"content-type": "text/event-stream"})


def response_events(*events):
    body = "".join(f"data: {json.dumps(ev)}\n\n" for ev in events) + "data: [DONE]\n\n"
    return httpx.Response(200, text=body, headers={"content-type": "text/event-stream"})


def check_request(request, protocol):
    assert request.method == "POST" and request.url == BASE + PATHS[protocol]
    body = json.loads(request.content)
    assert body["model"] == MODEL and body["stream"] is True
    if protocol == "messages":
        assert request.headers["x-api-key"] == KEY and request.headers["anthropic-version"] == "2023-06-01"
        assert "authorization" not in request.headers
        assert body["messages"][-1]["content"][0]["source"]["media_type"] == "image/jpeg"
    else:
        assert request.headers["authorization"] == f"Bearer {KEY}" and "x-api-key" not in request.headers
        if protocol == "responses":
            assert body["store"] is False and body["input"][-1]["content"][-1]["type"] == "input_image"
            assert body["reasoning"] == {"effort": "low"}
        else:
            assert body["messages"][-1]["content"][0]["type"] == "image_url"
            assert body["reasoning_effort"] == "low"
    if protocol == "messages":
        assert "thinking" not in body


@pytest.mark.parametrize("protocol", PATHS)
def test_probe_sends_one_synthetic_image_through_the_selected_adapter(monkeypatch, gateway, protocol):
    monkeypatch.setenv("FREEFALL_CUSTOM_FORMAT", protocol)
    frame, expected = custom._challenge()
    monkeypatch.setattr(custom, "_challenge", lambda: (frame, expected))
    seen = gateway(lambda request: stream(protocol, f'done "{expected}"'))
    assert asyncio.run(custom.probe(MODEL)) == "ok"
    (request,) = seen
    check_request(request, protocol)
    assert frame.b64() in request.content.decode() and KEY not in request.content.decode()


@pytest.mark.parametrize("protocol", PATHS)
def test_custom_profiles_cap_output_without_short_deadlines(monkeypatch, protocol):
    monkeypatch.setenv("FREEFALL_CUSTOM_FORMAT", protocol)
    provider = get_provider(f"custom:{MODEL}")
    assert provider.max_output_tokens == 384
    assert not hasattr(provider, "first_text_timeout_s")
    assert not hasattr(provider, "first_command_timeout_s")
    assert not hasattr(provider, "stream_idle_timeout_s")
    assert not hasattr(provider, "max_response_timeout_s")


def test_responses_retries_without_optional_reasoning_only_when_gateway_rejects_it(monkeypatch, gateway):
    monkeypatch.setenv("FREEFALL_CUSTOM_FORMAT", "responses")
    seen = gateway(
        lambda request: (
            httpx.Response(
                400,
                json={
                    "error": {"code": "unsupported_parameter", "param": "reasoning", "message": "Unsupported parameter"}
                },
            )
            if json.loads(request.content).get("reasoning")
            else stream("responses", 'done "ok"')
        )
    )
    provider = get_provider(f"custom:{MODEL}")

    async def run():
        return [part async for part in provider.stream([Message("user", "hello")], max_tokens=256)]

    assert asyncio.run(run())
    assert len(seen) == 2
    assert json.loads(seen[0].content)["reasoning"] == {"effort": "low"}
    assert "reasoning" not in json.loads(seen[1].content)


def test_chat_falls_back_when_gateway_rejects_optional_reasoning_field(monkeypatch, gateway):
    monkeypatch.setenv("FREEFALL_CUSTOM_FORMAT", "chat")
    seen = gateway(
        lambda request: (
            httpx.Response(
                400,
                json={"error": {"code": "unsupported_parameter", "message": "reasoning_effort is not supported"}},
            )
            if json.loads(request.content).get("reasoning_effort")
            else stream("chat", 'done "ok"')
        )
    )
    provider = get_provider(f"custom:{MODEL}")

    async def run():
        return [part async for part in provider.stream([Message("user", "hello")], max_tokens=256)]

    assert asyncio.run(run())
    assert len(seen) == 2
    assert json.loads(seen[0].content)["reasoning_effort"] == "low"
    assert "reasoning_effort" not in json.loads(seen[1].content)


@pytest.mark.parametrize("protocol", PATHS)
def test_custom_planner_in_app_dry_run(monkeypatch, gateway, protocol):
    monkeypatch.setenv("FREEFALL_CUSTOM_FORMAT", protocol)
    monkeypatch.setenv("FREEFALL_APP_KEYS", "FREEFALL_CUSTOM_API_KEY")
    cfg = Config(provider=f"custom:{MODEL}", decider="local")
    notes = " ".join(serve_notes(cfg))
    assert "uses FREEFALL_CUSTOM_API_KEY, from Freefall.app" in notes and KEY not in notes
    assert cfg.api_key("openai") == "official-openai-key" and cfg.api_key("anthropic") == "official-anthropic-key"
    assert get_provider(cfg.provider, cfg).name == cfg.provider
    seen = gateway(lambda request: stream(protocol, 'say "relay test"\ndone "complete"\n'))

    async def run():
        try:
            async with _session(cfg, "dry-run") as (ws, _), asyncio.timeout(8):
                await _send(ws, "input.text.append", text="Describe the main window for this test")
                while True:
                    event = json.loads(await ws.recv())
                    data = event["data"]
                    assert event["type"] != "error", data
                    if event["type"] == "computer.commands":
                        results = [dict(cmd_id=c["cmd_id"], at=1, ok=True) for c in data["cmds"]]
                        await _send(ws, "computer.command.results", results=results)
                    if event["type"] == "task.updated" and data["state"] in ("done", "stopped"):
                        assert data["state"] == "done", data
                        return
        finally:
            await _http.aclose_all()

    asyncio.run(run())
    (request,) = seen
    check_request(request, protocol)


@pytest.mark.parametrize("protocol", PATHS)
@pytest.mark.parametrize("split_after_launch", [False, True])
def test_drive_replans_after_launch_instead_of_opening_four_times(monkeypatch, gateway, protocol, split_after_launch):
    """A simulated client and synthetic frames; no real app, mouse or network."""
    as_brain_host(monkeypatch, "macos")
    monkeypatch.setenv("FREEFALL_CUSTOM_FORMAT", protocol)
    launch = 'open "网易云音乐"'
    replies = iter([(launch + "\n") * 4 + 'click 10 10\ndone "premature"\n', "click 100 60\n", 'done "played"\n'])
    split_at = len(launch) + 1 if split_after_launch else 3
    seen = gateway(lambda request: stream(protocol, next(replies), split_at))
    cfg = Config(provider=f"custom:{MODEL}", decider="local", app_response_timeout_s=0.1)
    task = "打开网易云，并随便播放一首歌"
    sent, images = [], []

    async def run():
        try:
            async with _session(cfg, "drive") as (ws, s), asyncio.timeout(5):
                s.capabilities.add(CAPABILITY)
                await _send(ws, "input.text.append", text=task)
                while True:
                    event = json.loads(await ws.recv())
                    data = event["data"]
                    assert event["type"] != "error", data
                    if event["type"] == "computer.commands":
                        (cmd,) = data["cmds"]
                        assert "cn_app_open" not in cmd  # no instant-command presentation override
                        sent.append(cmd["line"])
                        frame, _ = custom._challenge()
                        frame.t = s.clock.now()
                        frame.meta["captured"] = 2
                        s.ring.push(frame)
                        images.append(frame.b64())
                        await _send(ws, "computer.command.results", results=[dict(cmd_id=cmd["cmd_id"], at=1, ok=True)])
                    if event["type"] == "task.updated" and data["state"] in ("done", "stopped"):
                        assert data["state"] == "done" and data["title"] == task
                        return
        finally:
            await _http.aclose_all()

    asyncio.run(run())
    assert sent == [launch, "click 100 60", 'done "played"']
    assert len(seen) == 3
    second = json.dumps(json.loads(seen[1].content), ensure_ascii=False)
    assert images[0] in second and task in second and "(ok)" in second


SONG = "播放一首我喜欢的粤语歌"
UNPLAYED = 'done "网易云音乐当前显示歌曲《如愿》，但尚未开始播放。"'
PLAYED = 'done "正在播放《海阔天空》－Beyond"'
PROOF = dict(title="海阔天空", artist="Beyond", playing=True, changed=True, liked=True, cantonese=True)


def player_frame(icon="pause", *, width=1280, skip=True):
    """Synthetic player control strip, not a user's screenshot."""
    image = Image.new("RGB", (1280, 800), "white")
    draw = ImageDraw.Draw(image)
    draw.ellipse((484, 737, 526, 779), fill="#ff3e52")
    if icon == "pause":
        for x in (501, 509):
            draw.rectangle((x - 1, 750, x + 1, 766), fill="white")
    elif icon == "play":
        draw.polygon([(500, 749), (500, 767), (512, 758)], fill="white")
    if skip:
        for side in (-1, 1):
            x = 505 + side * 55
            draw.polygon([(x - side * 4, 751), (x - side * 4, 765), (x + side * 5, 758)], fill="#54596a")
    if width != image.width:
        image = image.resize((width, round(width * 800 / 1280)))
    buf = BytesIO()
    image.save(buf, "JPEG", quality=70)
    return Frame(buf.getvalue(), *image.size, 0)


@pytest.mark.parametrize("width", [800, 1024, 1280, 1600])
def test_pause_hint_requires_two_bars_and_transport_controls(width):
    assert pause_visible(player_frame(width=width))
    assert not pause_visible(player_frame("play", width=width))
    assert not pause_visible(player_frame("blank", width=width))
    assert not pause_visible(player_frame(skip=False, width=width))
    assert not pause_visible(Frame(b"invalid", width, 800, 0))


@pytest.fixture
def music_task(monkeypatch, gateway):
    """Real session and provider adapters; fake desktop, gateway and menu replies."""
    as_brain_host(monkeypatch, "macos")

    def test(
        replies,
        states=(),
        *,
        protocol="responses",
        title=SONG,
        opened=False,
        captured=2,
        same_pixels=False,
        status=True,
        front="网易云音乐",
        error_code="unverified",
        max_turns=0,
        held=(),
        controls=None,
        settle=0,
    ):
        monkeypatch.setenv("FREEFALL_CUSTOM_FORMAT", protocol)
        monkeypatch.setattr(zh_completion, "_SETTLE_S", settle)
        plan = iter(replies)
        menu = iter(states)

        def respond(request):
            item = next(plan)
            return item if isinstance(item, httpx.Response) else stream(protocol, item + "\n")

        seen = gateway(respond)
        cfg = Config(provider=f"custom:{MODEL}", decider="local", app_response_timeout_s=0.05, max_turns=max_turns)
        sent, errors, images = [], [], []

        async def run():
            try:
                async with _session(cfg, "drive") as (ws, s), asyncio.timeout(6):
                    s.capabilities.add(CAPABILITY)
                    queries = 0
                    if status:
                        s.capabilities.add(STATUS_CAPABILITY)
                    for task in ["打开网易云", title] if opened else [title]:
                        await _send(ws, "client.state", frontmost_app="Freefall" if opened else front, held=list(held))
                        await _send(ws, "input.text.append", text=task)
                        while True:
                            event = json.loads(await ws.recv())
                            data = event["data"]
                            if event["type"] == "error":
                                errors.append(data)
                            if event["type"] == "computer.commands":
                                (cmd,) = data["cmds"]
                                sent.append(cmd["line"])
                                # Unique, deterministic synthetic frames at the normal desktop resolution.
                                buf = BytesIO()
                                Image.new("RGB", (1280, 800), (len(sent) * 11 % 255, 30, 60)).save(buf, "JPEG")
                                pixels = s.ring.newest().jpeg if same_pixels else buf.getvalue()
                                frame = Frame(pixels, 1280, 800, s.clock.now(), meta={"captured": captured})
                                s.ring.push(frame)
                                images.append(frame.b64())
                                await _send(
                                    ws, "computer.command.results", results=[dict(cmd_id=cmd["cmd_id"], at=1, ok=True)]
                                )
                            if event["type"] == "ax.query":
                                assert data["cn_netease_status"] is True and "app" not in data
                                queries += 1
                                if controls and queries in controls:
                                    frame = player_frame(controls[queries])
                                    frame.t = s.clock.now()
                                    frame.meta["captured"] = 2 + queries
                                    s.ring.push(frame)
                                    images.append(frame.b64())
                                await _send(
                                    ws,
                                    "ax.result",
                                    query_id=data["query_id"],
                                    elements=[],
                                    cn_netease_status=next(menu),
                                )
                            if event["type"] == "task.updated" and data["state"] in ("done", "stopped"):
                                assert data["title"] == task
                                await s.job
                                if task == title:
                                    return data, s.cn_music_receipt
                                assert data["state"] == "done"
                                break
            finally:
                await _http.aclose_all()

        result, receipt = asyncio.run(run())
        assert len(seen) == len(replies) and not list(menu), (len(seen), errors)
        if receipt:
            assert result["state"] == "done" and not errors
        elif result["state"] == "stopped":
            assert [error["code"] for error in errors] == [error_code], errors
            assert errors[0]["message"] == result["notes"][-1]
        return result, sent, seen, images, receipt

    return test


@pytest.mark.parametrize(
    "event,category,detail",
    [
        ({"type": "error", "code": "invalid_api_key", "message": KEY}, "auth", "鉴权"),
        ({"type": "error", "code": "insufficient_quota", "message": KEY}, "quota", "额度"),
        ({"type": "error", "message": "Rate limit reached " + KEY}, "rate", "限流"),
        ({"type": "error", "error": "不支持图片输入 " + KEY}, "image", "图片"),
        ({"type": "error", "error": {"code": "model_not_found", "message": KEY}}, "model", "未找到模型"),
        (
            {"type": "response.failed", "response": {"error": {"code": "unsupported_parameter", "message": KEY}}},
            "request",
            "参数",
        ),
        (
            {"type": "response.incomplete", "response": {"incomplete_details": {"reason": "max_output_tokens"}}},
            "limit",
            "长度",
        ),
        (
            {"type": "response.completed", "response": {"status": "failed", "error": {"code": "server_error"}}},
            "temporary",
            "暂时不可用",
        ),
        ({"type": "response.completed", "response": {"status": "incomplete"}}, "unknown", "未识别"),
        ({"type": "response.refusal.done", "refusal": KEY}, "refusal", "拒绝"),
        ({"type": "error"}, "unknown", "未识别"),
        ({"type": "error", "code": "private-data", "message": "click 12 34\n" + KEY}, "unknown", "未识别"),
        ({"error": {"type": "server_error", "message": "insufficient balance " + KEY}}, "quota", "余额"),
    ],
)
def test_relay_notices_are_fixed_private_and_not_retried(music_task, event, category, detail):
    result, sent, _, _, receipt = music_task(
        ['open "网易云音乐"', response_events(event)], title="在网易云音乐" + SONG, error_code="error"
    )
    assert result["state"] == "stopped" and not receipt and sent == ['open "网易云音乐"']
    note = result["notes"][-1]
    assert note.startswith("自定义模型：") and detail in note and "核对已执行" in note
    assert all(part not in note for part in [KEY, "private-data", "click", "Model call failed", MODEL, "重试过一次"])
    assert custom.relay_error(event).category == category


@pytest.mark.parametrize(
    "code", ["server_error", "invalid_api_key", "insufficient_quota", "rate_limit_exceeded", "broken"]
)
def test_probe_only_returns_a_fixed_signal_without_retry(code, gateway):
    event = {"type": "error", "code": code, "message": "customer-private " + KEY}
    seen = gateway(lambda _: response_events(event))
    assert asyncio.run(custom.probe(MODEL)) == "relay:" + custom.relay_error(event).category
    assert len(seen) == 1


@pytest.mark.parametrize("http_failure", [False, True])
def test_transient_before_output_recovers_after_open_without_replaying_it(music_task, http_failure):
    error = (
        httpx.Response(503)
        if http_failure
        else response_events({"type": "error", "code": "server_error", "message": KEY})
    )
    result, sent, seen, images, receipt = music_task(
        ['open "网易云音乐"', error, "double 100 60", PLAYED, json.dumps(PROOF)],
        ["playing", "playing"],
        title="在网易云音乐" + SONG,
    )
    assert result["state"] == "done" and receipt and sent == ['open "网易云音乐"', "double 100 60"]
    resumed = json.dumps(json.loads(seen[2].content), ensure_ascii=False)
    assert "不要重复已完成的步骤" in resumed and "(ok)" in resumed and images[0] in resumed
    assert all(str(req.url) == BASE + PATHS["responses"] for req in seen)


def test_temporary_failure_only_retries_once_within_limit(music_task):
    event = {"type": "response.failed", "response": {"error": {"code": "server_error"}}}
    result, sent, _, _, _ = music_task([response_events(event), response_events(event)], error_code="error")
    assert result["state"] == "stopped" and "已自动重试过一次" in result["notes"][-1] and not sent


def test_no_retry_on_last_turn(music_task):
    result, sent, _, _, _ = music_task([httpx.Response(502)], error_code="error", max_turns=1)
    assert result["state"] == "stopped" and "已自动重试" not in result["notes"][-1] and not sent


def test_no_retry_while_client_reports_held_input(music_task):
    result, _, seen, _, _ = music_task([httpx.Response(503)], error_code="error", held=["cmd"])
    assert result["state"] == "stopped" and "已自动重试" not in result["notes"][-1] and len(seen) == 1


def test_no_retry_after_any_text_even_an_incomplete_line(music_task):
    event = response_events(
        {"type": "response.output_text.delta", "delta": "click 12"}, {"type": "error", "code": "server_error"}
    )
    result, sent, _, _, _ = music_task([event], error_code="error")
    assert result["state"] == "stopped" and not sent and "已自动重试" not in result["notes"][-1]


def test_read_only_review_failure_is_distinct_from_a_playback_failure(music_task):
    event = response_events({"type": "error", "code": "server_error"})
    result, sent, _, _, receipt = music_task(["double 100 60", PLAYED, event], ["playing"])
    assert result["state"] == "stopped" and not receipt and sent == ["double 100 60"]
    assert "暂时不可用" in result["notes"][-1] and "未能核验曲目" in result["notes"][-1]


@pytest.mark.parametrize("protocol", PATHS)
def test_open_then_select_liked_cantonese_and_check_playback(music_task, protocol):
    result, sent, seen, images, receipt = music_task(
        [UNPLAYED, "click 30 40", "double 100 60", PLAYED, json.dumps(PROOF)],
        ["playing", "playing"],
        protocol=protocol,
        opened=True,
    )
    assert result["state"] == "done" and receipt
    assert sent == ['open "网易云音乐"', "click 30 40", "double 100 60"]
    prompts = [json.dumps(json.loads(req.content), ensure_ascii=False) for req in seen]
    assert "我喜欢的音乐" in prompts[0] and "不凭歌手" in prompts[0]
    assert "没有选歌或播放操作" in prompts[1]
    check_request(seen[-1], protocol)
    assert "只读核对" in prompts[-1] and "Beyond" not in prompts[-1]
    assert images[-2] in prompts[-1] and images[-1] in prompts[-1]


@pytest.mark.parametrize("title", ["播放一首我喜欢的粤语", "帮我放首我喜欢的广东话。", "播放一首我喜欢的粤语歌"])
def test_read_playback_before_another_click_instead_of_chasing_rows(music_task, title):
    result, sent, seen, images, receipt = music_task(
        [
            "click 270 391\nwait 700",
            "double 544 396\nwait 1200",
            "double 603 400\nclick 528 396 right",
            PLAYED,
            json.dumps(PROOF),
        ],
        ["playing", "playing", "playing"],
        opened=True,
        title=title,
    )
    assert sent == ['open "网易云音乐"', "click 270 391", "wait 700", "double 544 396", "wait 1200"]
    assert result["state"] == "done" and result["title"] == title and receipt
    messages = [json.dumps(json.loads(req.content), ensure_ascii=False) for req in seen]
    assert "我喜欢的音乐" in messages[0] and "粤语版本" in messages[0]
    assert "菜单显示正在播放" in messages[2] and "不要再点击" in messages[2]
    assert images[2] in messages[-1] and images[4] in messages[-1]


def test_original_click_loop_is_stopped_before_ten_turns(music_task):
    result, sent, _, _, receipt = music_task(
        [
            "click 270 391\nwait 700",
            "click 266 391\nwait 800",
            "wait 1000",
            "double 544 396\nwait 1200",
            "double 603 400\nwait 1500",
            "double 504 393\nwait 1200",
            "click 528 396 right\nclick 591 395 right",
        ],
        ["playing"] * 3,
        title="播放一首我喜欢的粤语",
        opened=True,
    )
    assert result["state"] == "stopped" and not receipt and "停止重复操作" in result["notes"][-1]
    assert [cmd for cmd in sent if not cmd.startswith("wait")] == [
        'open "网易云音乐"',
        "click 270 391",
        "click 266 391",
        "double 544 396",
    ]


@pytest.mark.parametrize("pick", ["double 544 396", "click 544 396 x2"])
def test_first_pick_blocks_following_commands_on_same_image(music_task, pick):
    result, sent, _, _, receipt = music_task(
        [pick + "\ndouble 534 396\nclick 502 391 right\npress space", PLAYED, json.dumps(PROOF)], ["playing", "playing"]
    )
    assert sent == [pick] and result["state"] == "done" and receipt


def test_one_correction_only_while_still_paused(music_task):
    result, sent, _, _, receipt = music_task(
        ["double 544 396", "click 444 701\nclick 444 701", PLAYED, json.dumps(PROOF)],
        ["paused", "paused", "playing", "playing"],
    )
    assert sent == ["double 544 396", "click 444 701"] and result["state"] == "done" and receipt


@pytest.mark.parametrize(
    "stale", ['say "当前播放栏选中的是《如愿》，无法确认是粤语版本。"', UNPLAYED, 'say "看不清"\n' + UNPLAYED]
)
def test_playback_started_during_inference_replaces_stale_failure_with_fresh_review(music_task, stale):
    title = "在网易云播放一首我喜欢的粤语歌"
    track = PROOF | dict(title="让一切随风", artist="钟镇涛")
    result, sent, seen, frames, receipt = music_task(
        ['open "网易云音乐"', "double 513 395", stale, 'done "正在播放《让一切随风》－钟镇涛"', json.dumps(track)],
        ["paused", "playing", "playing", "playing"],
        title=title,
        controls={2: "pause"},
        settle=0.03,
    )
    assert result["state"] == "done" and receipt and sent == ['open "网易云音乐"', "double 513 395"]
    assert "让一切随风" in result["notes"][-1]
    resumed = json.dumps(json.loads(seen[3].content), ensure_ascii=False)
    assert "不要再点击" in resumed and frames[-1] in resumed
    assert frames[-1] in json.dumps(json.loads(seen[-1].content))


@pytest.mark.parametrize("protocol", PATHS)
def test_stale_menu_with_pause_icon_and_review_can_confirm_the_song(music_task, protocol):
    result, sent, seen, _, receipt = music_task(
        ["double 513 395", "click 505 758\n" + PLAYED, json.dumps(PROOF)],
        ["paused", "paused"],
        protocol=protocol,
        controls={1: "pause", 2: "pause"},
    )
    assert result["state"] == "done" and receipt and sent == ["double 513 395"]
    context = json.dumps(json.loads(seen[1].content), ensure_ascii=False)
    assert "暂停按钮" in context and "不要再点击" in context


@pytest.mark.parametrize("final, icon", [(None, "pause"), ("paused", None), ("paused", "play")])
def test_visual_evidence_cannot_override_focus_loss_a_frozen_frame_or_a_pause(music_task, final, icon):
    controls = {1: "pause"}
    if icon:
        controls[2] = icon
    result, sent, _, _, receipt = music_task(
        ["double 513 395", PLAYED, json.dumps(PROOF)],
        ["paused", final],
        controls=controls,
    )
    assert result["state"] == "stopped" and not receipt and sent == ["double 513 395"]


def test_paused_menu_with_visible_pause_icon_is_not_a_song_match_on_its_own(music_task):
    result, sent, _, _, receipt = music_task(
        ["double 513 395", PLAYED, json.dumps(PROOF | {"cantonese": False})],
        ["paused"],
        controls={1: "pause"},
    )
    assert result["state"] == "stopped" and not receipt and sent == ["double 513 395"]
    assert "正在播放" in result["notes"][-1] and "没有足够证据" in result["notes"][-1]


def test_no_correction_on_new_pause_icon_even_when_menu_lags(music_task):
    result, sent, _, _, receipt = music_task(
        ["double 513 395", "click 505 758", PLAYED, json.dumps(PROOF)],
        ["paused"] * 4,
        controls={1: "play", 2: "pause", 4: "pause"},
    )
    assert result["state"] == "done" and receipt and sent == ["double 513 395"]


def test_status_only_is_not_a_song_match_or_a_login_failure(music_task):
    result, _, _, _, receipt = music_task(["double 513 395", 'say "不确定版本。"'], ["playing"])
    assert result["state"] == "stopped" and not receipt
    assert "正在播放" in result["notes"][-1] and "登录" not in result["notes"][-1]


def test_still_paused_when_say_finishes_is_not_guessed_to_be_a_login_issue(music_task):
    result, _, _, _, receipt = music_task(["double 513 395", 'say "不确定版本。"'], ["paused", "paused"])
    assert result["state"] == "stopped" and not receipt
    assert "还没确认播放状态" in result["notes"][-1] and "登录" not in result["notes"][-1]


def test_visual_hint_is_never_accepted_from_the_wire_or_without_native_status(music_task):
    result, sent, _, _, receipt = music_task(
        ["double 513 395", PLAYED],
        ["pause_icon"],
        controls={1: "pause"},
    )
    assert result["state"] == "stopped" and not receipt and sent == ["double 513 395"]
    assert "未能读到" in result["notes"][-1]


@pytest.mark.parametrize("new_state", ["playing", None])
def test_no_correction_when_state_changed_while_planning(music_task, new_state):
    result, sent, _, _, receipt = music_task(
        ["double 544 396", "click 444 701", 'say "未能确认曲目。"'],
        ["paused", new_state, None],
    )
    assert result["state"] == "stopped" and not receipt and sent == ["double 544 396", 'say "未能确认曲目。"']


@pytest.mark.parametrize("claim", [UNPLAYED, PLAYED, 'done "已完成"', "task done 1\n" + PLAYED])
def test_claim_without_selection_is_not_a_successful_step(music_task, claim):
    result, sent, _, _, receipt = music_task([claim] * 3)
    assert result["state"] == "stopped" and not sent and not receipt
    assert "没有执行选歌或播放操作" in result["notes"][-1]


@pytest.mark.parametrize("options", [{"captured": 1}, {"same_pixels": True}])
def test_rejects_unchanged_and_pre_action_screens_before_review(music_task, options):
    result, sent, _, _, receipt = music_task(["double 100 60", PLAYED, PLAYED, PLAYED], **options)
    assert result["state"] == "stopped" and sent == ["double 100 60"] and not receipt


@pytest.mark.parametrize("options", [{"status": False}, {"front": "Spotify"}])
def test_no_extra_model_or_status_queries_outside_negotiated_player(music_task, options):
    result, sent, _, _, _ = music_task([UNPLAYED], **options)
    assert result["state"] == "stopped" and not sent


@pytest.mark.parametrize(
    "title, updates",
    [
        ("在网易云音乐播放一首我喜欢的歌", {"cantonese": False}),
        ("播放一首粤语歌", {"liked": False}),
        ("从我喜欢的音乐里放一首广东话歌", {}),
    ],
)
def test_only_requested_conditions_apply(music_task, title, updates):
    proof = "```json\n" + json.dumps(PROOF | updates) + "\n```"
    result, _, _, _, receipt = music_task(["double 100 60", PLAYED, proof], ["playing", "playing"], title=title)
    assert result["state"] == "done" and receipt


@pytest.mark.parametrize(
    "update",
    [
        dict(liked=False),
        dict(cantonese=False),
        dict(playing=False),
        dict(changed=False),
        dict(title="如愿"),
        dict(artist="其他歌手"),
        dict(liked="true"),
        dict(playing=1),
        dict(extra=1),
    ],
)
def test_menu_playing_is_not_proof_of_the_requested_song(music_task, update):
    result, sent, _, _, receipt = music_task(["double 100 60", PLAYED, json.dumps(PROOF | update)], ["playing"])
    assert result["state"] == "stopped" and sent == ["double 100 60"] and not receipt
    assert "没有足够证据" in result["notes"][-1] or "核验结果" in result["notes"][-1]


@pytest.mark.parametrize("reply", ["click 11 12", "{}", json.dumps(PROOF) + "\nclick 11 12", "not json"])
def test_read_only_review_never_produces_commands(music_task, reply):
    result, sent, _, _, _ = music_task(["double 100 60", PLAYED, reply], ["playing"])
    assert result["state"] == "stopped" and sent == ["double 100 60"]


@pytest.mark.parametrize(
    "states, replies, reason",
    [
        (["paused"] * 2, [PLAYED], "还没确认播放状态"),
        ([None], [PLAYED], "未能读到"),
        (["playing", "paused"], [PLAYED, json.dumps(PROOF)], "状态不一致"),
        (["playing", None], [PLAYED, json.dumps(PROOF)], "未能读到"),
        (["playing"] * 3, ['done "已播放"'] * 3, "没有足够证据"),
    ],
)
def test_native_state_required_before_and_after_review(music_task, states, replies, reason):
    result, sent, _, _, _ = music_task(["double 100 60", *replies], states)
    assert result["state"] == "stopped" and sent == ["double 100 60"] and reason in result["notes"][-1]


def test_say_is_not_song_playback(music_task):
    result, sent, _, _, _ = music_task(['say "请先登录网易云音乐。"'])
    assert result["state"] == "stopped" and sent == ['say "请先登录网易云音乐。"'] and "登录" in result["notes"][-1]


def test_negative_action_summary_is_not_retried(music_task):
    result, sent, _, _, _ = music_task(['done "消息未能发送。"'], title="发送一条消息")
    assert result["state"] == "stopped" and not sent


def test_negative_words_used_as_search_text_are_not_failures(music_task):
    result, _, _, _, _ = music_task(['done "已搜索未完成的订单"'], title="搜索未完成的订单")
    assert result["state"] == "done"


@pytest.mark.parametrize(
    "title",
    [
        "播放一首我喜欢的粤语歌吗？",
        "搜索我喜欢的粤语歌",
        "播放我喜欢的视频",
        "播放一首我喜欢的粤语歌然后暂停",
        "播放我喜欢的",
        "播放粤语",
        "播放一首我喜欢的粤语然后暂停",
        "播放一首我喜欢的粤语视频",
        "播放一首我喜欢的粤语吗？",
    ],
)
def test_no_song_review_for_other_requests(music_task, title):
    result, sent, _, _, _ = music_task(['done "正常回答"'], title=title)
    assert sent == ['done "正常回答"'] and result["state"] == "done"


@pytest.mark.parametrize("protocol", PATHS)
def test_no_official_key_or_endpoint_fallback(monkeypatch, protocol):
    monkeypatch.setenv("FREEFALL_CUSTOM_FORMAT", protocol)
    monkeypatch.delenv("FREEFALL_CUSTOM_API_KEY")
    with pytest.raises(ValueError):
        get_provider("custom:x")
    monkeypatch.setenv("FREEFALL_CUSTOM_API_KEY", KEY)
    monkeypatch.delenv("FREEFALL_CUSTOM_BASE_URL")
    with pytest.raises(ValueError):
        get_provider("custom:x")


@pytest.mark.parametrize(
    "base", ["http://remote.example", "https://user:pass@relay.example", BASE + "?key=x", BASE + "#f"]
)
def test_disallow_unsafe_base_even_with_global_cleartext_opt_in(monkeypatch, base):
    monkeypatch.setenv("FREEFALL_ALLOW_CLEARTEXT_BASE_URL", "1")
    monkeypatch.setenv("FREEFALL_CUSTOM_BASE_URL", base)
    with pytest.raises(ValueError):
        get_provider("custom:x")


@pytest.mark.parametrize("status", [401, 403, 404, 429, 503])
def test_failures_never_echo_secrets(gateway, status):
    gateway(lambda request: httpx.Response(status, json={"error": {"message": KEY}}))
    assert asyncio.run(custom.probe(MODEL)) == f"http:{status}"

    async def fail():
        provider = get_provider("custom:x")
        with pytest.raises(ProviderError) as error:
            _ = [part async for part in provider.stream([Message("user", "hello")])]
        assert KEY not in str(error.value)

    asyncio.run(fail())


@pytest.mark.parametrize(
    "reply,code",
    [("", "stream"), ("hello", "command"), ('done "purple"', "vision"), ('click 1 1\ndone "x"', "command")],
)
def test_success_requires_a_valid_visual_command(gateway, reply, code):
    gateway(lambda request: stream("responses", reply))
    assert asyncio.run(custom.probe(MODEL)) == code


@pytest.mark.parametrize("wire", ["chat", "responses"])
def test_reasoning_compatibility_never_retries_after_streaming_content(monkeypatch, wire):
    """A late relay error must not cause the current planner turn to restart."""
    from freefall.providers.custom import CustomChat, CustomResponses, RelayError
    from freefall.providers.openai_compatible import OpenAICompatibleProvider

    calls = 0

    async def partial_then_reject(self, messages, **kwargs):
        nonlocal calls
        calls += 1
        yield "click 100 200\n"
        if wire == "responses":
            raise RelayError("request", status=400, unsupported_reasoning=True)
        raise ProviderError("reasoning_effort is unsupported", status=400)

    if wire == "responses":
        monkeypatch.setattr(custom.OpenAIResponses, "stream", partial_then_reject)
        provider = CustomResponses(MODEL, api_key=KEY, base_url=BASE)
    else:
        monkeypatch.setattr(OpenAICompatibleProvider, "stream", partial_then_reject)
        provider = CustomChat(MODEL, KEY, BASE, vendor="custom", reasoning_effort="low")

    async def run():
        output = []
        with pytest.raises(ProviderError):
            async for part in provider.stream([Message("user", "hello")]):
                output.append(part)
        return output

    assert asyncio.run(run()) == ["click 100 200\n"]
    assert calls == 1, "content already reached the planner; do not restart the request"
