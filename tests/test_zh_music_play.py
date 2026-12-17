"""Native Play is a constrained two-step user request. No model, desktop or real credentials."""

import asyncio
from types import SimpleNamespace

import pytest
from brain_host import as_brain_host
from test_instant import HEADER, NoNetwork, ack, client, send, until

from freefall import instant
from freefall.commands import Command, parse_line
from freefall.safety.gate import SafetyGate, Verdict
from freefall.server.zh_app_open import (
    CAPABILITY,
    CONTROL_CAPABILITY,
    MUSIC_CONTEXT_S,
    PAUSE_LINE,
    PLAY_CAPABILITY,
    PLAY_LAUNCH,
    PLAY_LINE,
    RESUME_LINE,
    AppOpen,
    MusicControl,
    refine,
)

TASK = "打开网易云，并随便播放一首歌"


def request(text, *, mode="drive", user=True, **overrides):
    values = dict(
        capabilities={CAPABILITY, PLAY_CAPABILITY, CONTROL_CAPABILITY},
        state={"frontmost_app": "Freefall"},
        serial=2,
        cn_music_receipt=None,
        clock=SimpleNamespace(now=lambda: 30),
        platform="macos",
        local=False,
        target_app=None,
        capture_mode="screen",
    )
    return refine(SimpleNamespace(**(values | overrides)), text, mode, instant.match(text), user=user)


@pytest.mark.parametrize(
    "text,line",
    [
        ("暂停", PAUSE_LINE),
        ("暂停播放", PAUSE_LINE),
        ("请帮我暂停一下音乐。", PAUSE_LINE),
        ("继续播放", RESUME_LINE),
        ("恢复播放音乐", RESUME_LINE),
        ("暂停网易云音乐", PAUSE_LINE + ".named"),
        ("把网易云暂停一下", PAUSE_LINE + ".named"),
        ("网易云音乐继续播放", RESUME_LINE + ".named"),
        ("继续播放网易云音乐", RESUME_LINE + ".named"),
    ],
)
def test_control_scope_and_syntax(text, line):
    assert request(text, cn_music_receipt=(2, 25)) == MusicControl("music", text=line)
    assert request(text, state={"frontmost_app": "网易云音乐"}) == MusicControl("music", text=line)
    assert not isinstance(parse_line(line), Command)
    assert isinstance(request(text), MusicControl) == line.endswith(".named")


@pytest.mark.parametrize(
    "text",
    [
        "不要暂停",
        "暂停吗？",
        "暂停下载",
        "暂停视频",
        "暂停 Freefall",
        "继续执行",
        "暂停后退出",
        "暂停QQ音乐",
        "暂停网易云并开微信",
        "播放七里香",
        "取消",
        "停",
        "停止",
        "暂停\n播放",
        "cn.netease.pause",
    ],
)
def test_control_does_not_hijack_other_tasks_or_emergency_stop(text):
    assert not isinstance(request(text, cn_music_receipt=(2, 25)), MusicControl)


@pytest.mark.parametrize(
    "overrides",
    [
        {"mode": "background"},
        {"mode": "dry-run"},
        {"mode": "guide"},
        {"target_app": "网易云音乐"},
        {"user": False},
        {"local": True},
        {"live": True},
        {"capture_mode": "app"},
        {"platform": "windows"},
        {"capabilities": {CAPABILITY, PLAY_CAPABILITY}},
        {"capabilities": {CAPABILITY, CONTROL_CAPABILITY}},
    ],
)
def test_follow_up_requires_local_user_in_negotiated_drive_mode(overrides):
    for text in ("暂停", "暂停网易云音乐", "继续播放"):
        assert not isinstance(request(text, cn_music_receipt=(2, 25), **overrides), MusicControl)


def test_expired_replaced_or_unrelated_context_is_not_a_player_command():
    assert request("暂停", cn_music_receipt=(1, 25)) is None
    assert request("暂停", cn_music_receipt=(2, 29 - MUSIC_CONTEXT_S)) is None
    assert request("暂停", cn_music_receipt=(2, 25), state={"frontmost_app": "Safari"}) is None
    assert request("暂停", cn_music_receipt=(2, 25), state={"frontmost_app": ["网易云音乐"]}) is None


@pytest.mark.parametrize("spoken_pause", [False, True])
def test_play_then_pause_then_resume_over_one_session_without_a_model(monkeypatch, spoken_pause):
    as_brain_host(monkeypatch, "macos")
    offline = NoNetwork(monkeypatch)

    async def run():
        async with client("drive", decider="local", stt="fake:暂停") as (ws, s):
            s.capabilities.update([CAPABILITY, PLAY_CAPABILITY, CONTROL_CAPABILITY])
            for title, line, state in [
                (TASK, PLAY_LINE, "playing"),
                ("暂停", PAUSE_LINE, "paused"),
                ("暂停播放", PAUSE_LINE, "paused"),
                ("继续播放", RESUME_LINE, "playing"),
                ("暂停网易云音乐", PAUSE_LINE + ".named", "paused"),
            ]:
                await send(ws, "client.state", frontmost_app="Freefall")
                if spoken_pause and title == "暂停":
                    await ws.send(HEADER.pack(2, 0, 1) + b"\x00\x10\x00\xf0" * 4000)
                    await send(ws, "input.audio.end")
                else:
                    await send(ws, "input.text.append", text=title)
                await until(ws, "task.updated", title=title, state="active", origin="user")
                if title == TASK:
                    (launch,) = (await until(ws, "computer.commands"))["cmds"]
                    await ack(ws, launch)
                assert (await until(ws, "computer.safety.finished"))["outcome"] == "allow"
                (cmd,) = (await until(ws, "computer.commands"))["cmds"]
                assert cmd["line"] == line and cmd["mode"] == "drive"
                assert not {"target", "element", "cn_app_open"}.intersection(cmd)
                await send(
                    ws,
                    "computer.command.results",
                    results=[dict(cmd_id=cmd["cmd_id"], ok=True, observed={"playback": state})],
                )
                await until(ws, "task.updated", title=title, state="done")
                await asyncio.wait_for(s.job, 1)
                assert s.cn_music_receipt[0] == s.serial
            assert s.serial == 6
            await s.stop()
            assert s.cn_music_receipt is None

    asyncio.run(run())
    assert not offline.calls


@pytest.mark.parametrize("reported", ["playing", None, "not_paused"])
def test_pause_must_be_verified_no_fallback_or_retry(monkeypatch, reported):
    as_brain_host(monkeypatch, "macos")
    offline = NoNetwork(monkeypatch)

    async def run():
        async with client("drive", decider="local") as (ws, s):
            s.capabilities.update([CAPABILITY, PLAY_CAPABILITY, CONTROL_CAPABILITY])
            await send(ws, "client.state", frontmost_app="网易云音乐")
            await send(ws, "input.text.append", text="暂停")
            (cmd,) = (await until(ws, "computer.commands"))["cmds"]
            assert cmd["line"] == PAUSE_LINE
            await send(
                ws,
                "computer.command.results",
                results=[dict(cmd_id=cmd["cmd_id"], ok=True, observed={"playback": reported})],
            )
            assert (await until(ws, "error", code="instant"))["message"].endswith("music_pause_unverified")
            await until(ws, "task.updated", title="暂停", state="stopped")
            await asyncio.wait_for(s.job, 1)
            assert s.serial == 1 and s.cn_music_receipt is None

    asyncio.run(run())
    assert not offline.calls


@pytest.mark.parametrize(
    "text",
    [TASK, "请帮我打开网易云音乐，然后播放一首歌。", "打开网易云 并 播放音乐", "打开网易云放首歌", "启动网易云播放"],
)
def test_whole_request(text):
    assert request(text) == AppOpen("open", text="网易云音乐", presentation=PLAY_LAUNCH)
    assert not isinstance(parse_line(PLAY_LINE), Command)


@pytest.mark.parametrize(
    "text",
    [
        "打开网易云",
        "打开网易云，并播放周杰伦的歌",
        "打开网易云播放我喜欢的歌",
        "打开网易云播放一首歌再关闭",
        "打开网易云不要播放",
        "打开网易云，切换到随机播放",
        "后台打开网易云并播放",
        "打开网易云播放一首歌？",
        "打开QQ音乐播放音乐",
        "打开网易云并播放\n一首歌",
    ],
)
def test_not_a_play_shortcut(text):
    intent = request(text)
    assert not isinstance(intent, AppOpen) or not intent.music


@pytest.mark.parametrize(
    "options",
    [
        dict(capabilities={CAPABILITY}),
        dict(capabilities={PLAY_CAPABILITY}),
        dict(user=False),
        dict(local=True),
        dict(target_app="other"),
        dict(capture_mode="app"),
        dict(platform="windows"),
        dict(mode="guide"),
        dict(mode="background"),
        dict(mode="dry-run"),
    ],
)
def test_outside_scope_keeps_the_planner(options):
    assert request(TASK, **options) is None


@pytest.mark.parametrize(
    "failure", [None, "open_not_found", "music_unverified", "music_target_changed", "missing_proof"]
)
def test_real_socket_gate_and_independent_receipts(monkeypatch, failure):
    as_brain_host(monkeypatch, "macos")
    offline = NoNetwork(monkeypatch)

    async def run():
        async with client("drive", decider="local") as (ws, s):
            s.capabilities.update([CAPABILITY, PLAY_CAPABILITY])
            await send(ws, "input.text.append", text=TASK)
            await until(ws, "task.updated", title=TASK, state="active", origin="user")
            for line in ['open "网易云音乐"', PLAY_LINE]:
                assert (await until(ws, "computer.safety.finished"))["outcome"] == "allow"
                (cmd,) = (await until(ws, "computer.commands"))["cmds"]
                assert cmd["line"] == line and cmd["mode"] == "drive"
                assert cmd.get("cn_app_open") == (PLAY_LAUNCH if line != PLAY_LINE else None)
                if failure and (failure == "open_not_found" or line == PLAY_LINE):
                    if failure == "missing_proof":
                        await ack(ws, cmd)
                    else:
                        await ack(ws, cmd, ok=False, error=failure)
                    why = (await until(ws, "error", code="instant"))["message"]
                    if failure == "missing_proof":
                        assert why.endswith("music_unverified")
                    break
                if line == PLAY_LINE:
                    assert "target" not in cmd and "element" not in cmd
                    await send(
                        ws,
                        "computer.command.results",
                        results=[dict(cmd_id=cmd["cmd_id"], ok=True, observed={"playback": "playing"})],
                    )
                else:
                    await ack(ws, cmd)
            await until(ws, "task.updated", title=TASK, state="stopped" if failure else "done")
            await asyncio.wait_for(s.job, 1)
            assert s.serial == (1 if failure == "open_not_found" else 2)

    asyncio.run(run())
    assert not offline.calls


def test_declined_menu_action_never_reaches_the_client(monkeypatch):
    as_brain_host(monkeypatch, "macos")
    offline = NoNetwork(monkeypatch)
    assess = SafetyGate.assess

    async def ask_for_play(self, cmd, *args, **kwargs):
        if cmd.verb == "el_press":
            return Verdict("confirm", "test")
        return await assess(self, cmd, *args, **kwargs)

    monkeypatch.setattr(SafetyGate, "assess", ask_for_play)

    async def run():
        async with client("drive", decider="local") as (ws, s):
            s.capabilities.update([CAPABILITY, PLAY_CAPABILITY])
            await send(ws, "input.text.append", text=TASK)
            (launch,) = (await until(ws, "computer.commands"))["cmds"]
            await ack(ws, launch)
            question = await until(ws, "confirm.request")
            assert "播放" in question["summary"]
            await send(ws, "confirm.reply", confirm_id=question["confirm_id"], approved=False)
            await until(ws, "task.updated", title=TASK, state="stopped")
            await asyncio.wait_for(s.job, 1)
            assert s.sent_cmd_id == launch["cmd_id"]

    asyncio.run(run())
    assert not offline.calls
