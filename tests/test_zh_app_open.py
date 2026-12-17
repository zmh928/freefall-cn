"""Negotiated Chinese launch path. Real local socket, no model or desktop input."""

import asyncio
from types import SimpleNamespace

import pytest
from brain_host import as_brain_host
from test_instant import HEADER, NoNetwork, ack, client, send, until

from freefall import instant
from freefall.brain import BrainConfig
from freefall.server.zh_app_open import CAPABILITY, AppOpen, configure_planner, failure_detail, refine


def test_failure_detail_requires_both_the_opt_in_and_a_real_denial():
    msg = "Task stopped: command failed or denied"
    cfg = SimpleNamespace(observe_after_open=True)
    result = SimpleNamespace(timings=[SimpleNamespace(extra={"error": "stale_target"})])
    assert failure_detail(cfg, result, msg) == msg
    result.timings.append(SimpleNamespace(extra={"verdict": "deny"}))
    assert failure_detail(SimpleNamespace(), result, msg) == msg
    assert failure_detail(cfg, result, msg) == "Task stopped: target changed, action not approved"
    assert failure_detail(cfg, result, "Task exceeded its time limit") == "Task exceeded its time limit"


def request(text, *, user=True, mode="background", **overrides):
    values = dict(capabilities={CAPABILITY}, platform="macos", local=False, target_app=None, capture_mode="screen")
    return refine(SimpleNamespace(**(values | overrides)), text, mode, instant.match(text), user=user)


@pytest.mark.parametrize(
    "text, expected",
    [
        ("打开网易云", "网易云音乐"),
        ("打开网易云音乐。", "网易云音乐"),
        ("给我打开网易云 APP。", "网易云音乐"),
        ("打开WhatsApp", "WhatsApp"),
        ("帮我打开网易云音乐吧", "网易云音乐"),
        ("请帮我打开一下微信。", "微信"),
        ("打开 Safari", "Safari"),
        ("启动Chrome", "Google Chrome"),
        ("打开gpt", "ChatGPT"),
        ("打开 GPT", "ChatGPT"),
        ("启动Gpt", "ChatGPT"),
        ("请帮我打开一下 G P T。", "ChatGPT"),
        ("切换到 Chat GPT", "ChatGPT"),
        ("打开GPT-4", "GPT-4"),
        ("打开 GPT 工具箱", "GPT 工具箱"),
        ("切换到 Visual Studio Code", "Visual Studio Code"),
        ("唤起QQ音乐", "QQ音乐"),
    ],
)
def test_simple_request(text, expected):
    assert request(text) == AppOpen("open", text=expected, presentation="show")


@pytest.mark.parametrize(
    "text",
    [
        "打开了吗，我没看到应用界面啊",
        "打开网易云了吗",
        "打开 网易云并播放音乐",
        "打开网易云，并随便播放一首歌",
        "打开GPT并提问",
        "打开 GPT 然后输入你好",
        "打开网易云播放我喜欢的歌",
        "打开微信给小张发信息",
        "打开微信扫一扫",
        "打开微信和音乐",
        "打开 Safari 然后搜索",
        "打开微信\n删除消息",
        "不要打开网易云",
        "打开https://example.com",
        "打开~/Downloads",
        "打开系统设置的声音页面",
        "打开网易云？",
        "打开Chrome and click",
    ],
)
def test_never_split_or_rewrite_other_tasks(text):
    assert request(text) is None


@pytest.mark.parametrize(
    "options",
    [
        dict(capabilities=set()),
        dict(user=False),
        dict(mode="guide"),
        dict(platform="windows"),
        dict(platform="linux"),
        dict(target_app="FixtureApp"),
        dict(capture_mode="app"),
        dict(local=True),
    ],
)
def test_old_clients_replay_private_guide_and_other_platforms_keep_upstream_behavior(options):
    assert request("打开网易云", **options) is None
    assert request("打开 GPT", **options) == instant.Intent("open", text="GPT")
    assert request("打开 Safari", **options) == instant.Intent("open", text="Safari")


@pytest.mark.parametrize("text", ["打开 https://example.com", "打开 ~/Downloads", "open Safari", "下一个标签页"])
def test_ordinary_commands_unchanged(text):
    assert request(text) == instant.match(text)


@pytest.mark.parametrize(
    "overrides",
    [
        dict(capabilities=set()),
        dict(mode="background"),
        dict(mode="guide"),
        dict(mode="dry-run"),
        dict(platform="linux"),
        dict(target_app="FixtureApp", capture_mode="app"),
        dict(local=True),
        dict(provider="openai:example"),
    ],
)
def test_launch_observation_is_opt_in(overrides):
    values = dict(capabilities={CAPABILITY}, platform="macos", local=False, target_app=None, capture_mode="screen")
    s = SimpleNamespace(**(values | {"mode": "drive"} | overrides))
    brain = SimpleNamespace(
        provider=SimpleNamespace(name=overrides.get("provider", "custom:test")), cfg=BrainConfig(), hints=[]
    )
    configure_planner(s, brain)
    assert not brain.cfg.observe_after_open and not brain.hints


@pytest.mark.parametrize(
    "mode, text, spoken, hint, error",
    [
        ("background", "打开网易云", False, "show", None),
        ("background", "打开网易云音乐。", True, "show", None),
        ("background", "后台打开网易云", False, "background", None),
        ("drive", "在后台打开网易云音乐", False, "background", None),
        ("drive", "打开gpt", False, "show", None),
        ("background", "后台打开 GPT", False, "background", None),
        ("drive", "打开 G P T", True, "show", None),
        ("dry-run", "打开网易云", False, None, None),
        ("background", "打开网易云", False, "show", "app_window_unverified"),
        ("background", "打开网易云", False, "show", "open_not_found"),
    ],
)
def test_one_gated_line_then_done_or_stopped(monkeypatch, mode, text, spoken, hint, error):
    as_brain_host(monkeypatch, "macos")
    offline = NoNetwork(monkeypatch)

    async def run():
        async with client(mode, stt="fake:" + text, decider="fake") as (ws, s):
            s.capabilities.add(CAPABILITY)
            if spoken:
                # The fake recognizer emits three space-delimited words per second.
                await ws.send(HEADER.pack(2, 0, 1) + b"\x00\x10\x00\xf0" * (4000 * len(text.split())))
                await send(ws, "input.audio.end")
            else:
                await send(ws, "input.text.append", text=text)
            await until(ws, "task.updated", title=text, state="active", origin="user")
            assert (await until(ws, "computer.safety.finished"))["outcome"] == "allow"
            (cmd,) = (await until(ws, "computer.commands"))["cmds"]
            expected = "网易云音乐" if "网易云" in text else "ChatGPT"
            assert cmd["line"] == f'open "{expected}"' and cmd["mode"] == mode
            assert cmd.get("cn_app_open") == hint
            await ack(ws, cmd, ok=not error, error=error)
            if error:
                reason = "no app or folder" if error == "open_not_found" else error
                assert reason in (await until(ws, "error", code="instant"))["message"]
            await until(ws, "task.updated", title=text, state="stopped" if error else "done")
            await asyncio.wait_for(s.job, 1)
            assert s.serial == 1
            # An ordinary open in the next task must not inherit the presentation.
            await send(ws, "input.text.append", text="open Safari")
            (second,) = (await until(ws, "computer.commands"))["cmds"]
            assert "cn_app_open" not in second
            await ack(ws, second)
            await asyncio.wait_for(s.job, 1)

    asyncio.run(run())
    assert not offline.calls
