"""Community extension for user-requested macOS launches.

Keep the original task title and the upstream `open` verb, safety gate and ack.
Only a negotiated instant run can attach a presentation hint or request the
player's own menu controls. Model output never selects either extension.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from .. import instant
from ..commands import Command
from ..platforms import resolve_platform

CAPABILITY = "cn.app-open"
PLAY_CAPABILITY = "cn.netease-play"
CONTROL_CAPABILITY = "cn.netease-control"
PLAY_LINE = "cn.netease.play"  # deliberately not a command in the model grammar
PLAY_LAUNCH = "show-for-playback"
PAUSE_LINE = "cn.netease.pause"
RESUME_LINE = "cn.netease.resume"
MUSIC_CONTEXT_S = 600
_MUSIC_ACTION = re.compile(
    r"(?:请)?(?:帮我|给我|麻烦你)?(?:(?:把)?(?P<before>网易云(?:音乐)?))?"
    r"(?P<action>暂停|继续播放|恢复播放|播放)(?:一下)?(?P<after>网易云(?:音乐)?)?"
    r"(?:的?(?:音乐|歌曲|播放))?(?:吧)?[。！!]?"
)
_OPEN_AND_PLAY = re.compile(
    r"(?:请)?(?:帮我|给我|麻烦你)?(?:打开|启动|唤起)(?:一下)?网易云(?:音乐)?"
    r"[,，、]?(?:并且|并|然后|之后|接着|再|顺便)?(?:帮我|给我)?(?:随便|随意)?"
    r"(?:播放|放)(?:一下)?(?:一首歌(?:曲)?|一首音乐|一首|首歌|音乐|歌曲|歌)?(?:吧)?[。！!]?"
)
_ALIASES = {
    "网易云": "网易云音乐",
    "谷歌浏览器": "Google Chrome",
    "chrome": "Google Chrome",
    "gpt": "ChatGPT",
    "g p t": "ChatGPT",
    "chat gpt": "ChatGPT",
    "chat g p t": "ChatGPT",
}
_REQUEST = re.compile(
    r"(?:请\s*)?(?:(?:帮我|给我|帮忙|麻烦你?)\s*)?(?P<background>(?:在)?后台\s*)?"
    r"(?:打开|启动|切换到|唤起)\s*(?:一下\s*)?(?P<name>[\w][\w &+'-]{0,59}?)(?:吧|一下)?[。！!]?"
)
# Never execute only the first clause of a question or multi-step request.
_OTHER = re.compile(
    r"然后|并|接着|之后|再|后|以及|同时|顺便|不要|别|帮我|打开|启动|切换|搜索|查找|播放|点击|输入|发送|"
    r"下载|登录|退出|关闭|删除|看看|一下|的|里面|了吗|没有|给|发消息|发信息|发条|扫一扫|怎么|为什么|能不能|是否|"
    r"和|或者|还是|帮忙|执行|新建|保存|文件夹|网页|网站|页面|链接|[吗呢么没了啊]$"
)


@dataclass(frozen=True)
class AppOpen(instant.Intent):
    presentation: str = "show"

    @property
    def music(self) -> bool:
        return self.presentation == PLAY_LAUNCH


@dataclass(frozen=True)
class MusicControl(instant.Intent):
    """A single menu action against a running player. Never launch it."""

    @property
    def music(self) -> bool:
        return True


class PlayMenu(Command):
    """One named accessibility press, not a key or an element at guessed coordinates.

    The same target goes through the ordinary element risk check and must
    be resolved and verified by the app. Never parsed from a model reply.
    """

    def __init__(self, line=PLAY_LINE):
        pause = line in (PAUSE_LINE, PAUSE_LINE + ".named")
        if not pause and line not in (PLAY_LINE, RESUME_LINE, RESUME_LINE + ".named"):
            raise ValueError("invalid playback action")
        self.expected = "paused" if pause else "playing"
        title = "网易云音乐 → 控制 → " + ("暂停" if pause else "播放")
        super().__init__("el_press", {"element": {"role": "AXMenuItem", "title": title}}, line)


def _music_request(session, text: str) -> MusicControl | None:
    """Never infer a player from task titles, model output or past sessions."""
    match = _MUSIC_ACTION.fullmatch(text)
    if not match or (match["before"] and match["after"]):
        return None
    named = match["before"] or match["after"]
    if not named:
        front = session.state.get("frontmost_app")
        if front not in ("网易云音乐", "网易云", "NetEaseMusic", "NetEase Music"):
            # Typing in the menu-bar popover may put Freefall itself in front.
            receipt = session.cn_music_receipt
            if front not in (None, "", "Freefall") or not receipt:
                return None
            serial, when = receipt
            if serial != session.serial or not 0 <= session.clock.now() - when <= MUSIC_CONTEXT_S:
                return None
    line = PAUSE_LINE if match["action"] == "暂停" else RESUME_LINE
    return MusicControl("music", text=line + (".named" if named else ""))


def plan(intent, frame, pointer, executor, mode):
    if isinstance(intent, MusicControl):
        if mode != "drive":
            raise instant.InstantError("mode_unavailable")
        executor.cn_intent = intent
        return [intent.text]
    lines = instant.plan(intent, frame.width, frame.height, pointer)
    if isinstance(intent, AppOpen) and mode != "dry-run":
        executor.cn_intent = intent
        if intent.music:
            lines.append(PLAY_LINE)
    return lines


def resolve_menu(intent, lines, commands):
    """Private lines are valid only for exactly the user-matched batch."""
    if isinstance(intent, MusicControl):
        if lines != [intent.text] or intent.text == PLAY_LINE:
            raise ValueError("invalid playback control")
        commands[0] = PlayMenu(intent.text)
    elif isinstance(intent, AppOpen) and intent.music:
        if (
            len(lines) != 2
            or not isinstance(commands[0], Command)
            or commands[0].verb != "open"
            or commands[0].args.get("text") != intent.text
            or lines[1] != PLAY_LINE
        ):
            raise ValueError("invalid playback batch")
        commands[1] = PlayMenu()


def _enabled(session) -> bool:
    return (
        CAPABILITY in session.capabilities
        and not session.local
        and not session.target_app
        and session.capture_mode == "screen"
        and resolve_platform(session.platform) == "macos"
    )


def failure_detail(config, result, message: str) -> str:
    """Keep upstream diagnostics unless an opted-in planner recorded a denial."""
    if message != "Task stopped: command failed or denied" or not getattr(config, "observe_after_open", False):
        return message
    timings = getattr(result, "timings", None)
    if not timings or timings[-1].extra.get("verdict") != "deny":
        return message
    changed = any(t.extra.get("error") == "stale_target" for t in timings)
    return "Task stopped: " + ("target changed, " if changed else "") + "action not approved"


def configure_planner(session, brain) -> None:
    """A relay may repeat open in one reply, before any screen feedback."""
    if session.mode == "drive" and _enabled(session) and brain.provider.name.startswith("custom:"):
        brain.cfg.observe_after_open = True
        brain.hints.append(
            'A leading open "App" ends your turn. If the launch succeeded, check the current screenshot and '
            "continue the remaining task using visible controls. Do not reopen the same app repeatedly. "
            "If blocked, use say to explain why. Opening the app alone does not complete a multi-step task."
        )


def refine(session, text: str, mode: str, original: instant.Intent | None, *, user: bool) -> instant.Intent | None:
    """Return the upstream match unchanged outside our local desktop scope."""
    if (
        not user
        or not _enabled(session)
        or mode not in {"background", "drive", "dry-run"}
        or len(text) > 100
        or not text.isprintable()
    ):
        return original
    if mode == "drive" and PLAY_CAPABILITY in session.capabilities and not getattr(session, "live", None):
        compact = text.replace(" ", "")
        if _OPEN_AND_PLAY.fullmatch(compact):
            return AppOpen("open", text="网易云音乐", presentation=PLAY_LAUNCH)
        if CONTROL_CAPABILITY in session.capabilities and (control := _music_request(session, compact)):
            return control
    match = _REQUEST.fullmatch(text.strip())
    if not match:
        return original
    name = match["name"].strip()
    # A dictated app suffix, but never strip part of a name like WhatsApp.
    name = re.sub(r"(?<=[一-鿿])\s*app$", "", name, flags=re.I)
    if not name or _OTHER.search(name):
        # Even with a space after 打开, do not mistake a task for an app name.
        return None
    # Normalize spacing only for exact aliases; keep other app names intact.
    name = _ALIASES.get(" ".join(name.casefold().split()), name)
    parsed = instant.match("打开 " + name, platform="macos")
    if not parsed or parsed.kind != "open" or parsed.text != name:
        return original
    return AppOpen("open", text=name, presentation="background" if match["background"] else "show")
