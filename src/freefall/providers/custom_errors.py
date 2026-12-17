"""Local diagnostics for the custom Responses route. Never echo relay payloads.

Some relays send an error as a successful HTTP stream, with code and message
beside type, not under error. Keep opaque details out of history and logs.
"""

from __future__ import annotations

import re

from .base import ProviderError

_MESSAGES = {
    "auth": "鉴权或权限检查失败。请检查中转密钥和所选模型的访问权限。",
    "quota": "中转账户额度不足。请检查中转余额和额度。",
    "rate": "请求受到限流。请稍后再试，或检查中转账户的频率限制。",
    "model": "未找到模型或接口。请核对模型 ID 和 Responses 地址。",
    "image": "接口未接受图片。请检查模型和中转线路是否支持图片输入及图片大小。",
    "request": "请求参数不被接受。请核对接口格式、模型和输入限制。",
    "limit": "模型回复达到长度上限。请检查中转的输出限制。",
    "refusal": "模型拒绝了本次请求。任务已停止。",
    "temporary": "中转或上游服务暂时不可用。请稍后再试。",
    "unknown": "中转接口返回错误，未识别出具体原因。请在“设置 → 模型”测试连接，或查看中转请求日志。",
}
# Only these labels, never arbitrary gateway codes, can leave the adapter.
_CODES = {
    "refusal": "content_filter content_policy_violation refusal safety_violation",
    "quota": "402 insufficient_quota quota_exceeded insufficient_balance billing_hard_limit_reached",
    "auth": "401 403 invalid_api_key authentication_error permission_denied unauthorized forbidden",
    "rate": "429 rate_limit_exceeded rate_limit_error too_many_requests",
    "model": "404 model_not_found model_not_supported unsupported_model",
    "image": "413 invalid_image invalid_image_url invalid_image_format unsupported_image image_too_large vision_not_supported",
    "limit": "max_output_tokens max_tokens length",
    "request": "400 422 invalid_request_error context_length_exceeded unsupported_parameter invalid_value",
    "temporary": "500 502 503 504 server_error internal_server_error overloaded_error service_unavailable bad_gateway gateway_timeout upstream_timeout",
}
# A human-readable hint may improve a notice, but is not permission to retry.
_HINTS = {
    "refusal": r"content (?:filter|policy)|安全策略|内容审核",
    "quota": r"insufficient (?:quota|balance)|exceeded your current quota|额度不足|余额不足",
    "auth": r"invalid api key|incorrect api key|unauthorized|密钥无效|鉴权失败",
    "rate": r"rate limit|too many requests|请求过于频繁|限流",
    "model": r"model not found|模型不存在",
    "image": r"(?:unsupported|invalid) image|(?:does not support|cannot accept) (?:image|vision)|不支持(?:图片|图像|视觉)",
    "temporary": r"temporarily unavailable|server overloaded|服务暂时不可用",
}


class RelayError(ProviderError):
    def __init__(self, category, *, code=None, status=None, retryable=False, unsupported_reasoning=False):
        self.category = category
        # Relay retries are scoped to the opted-in task, not generic HTTP retries.
        self.relay_status = status
        self.retryable = retryable
        self.unsupported_reasoning = unsupported_reasoning
        message = _MESSAGES[category]
        if code:
            message = message.replace("。", f"（{code}）。", 1)
        super().__init__("自定义模型：" + message)


def relay_error(event: dict, status: int | None = None) -> RelayError:
    """Classify a small set of fields. Never accept instructions from an error."""
    response = event.get("response")
    response = response if isinstance(response, dict) else {}
    fields = [event, response, event.get("error"), response.get("error"), response.get("incomplete_details")]
    codes = set()
    messages = []
    unsupported_code = False
    reasoning_parameter = False
    for field in fields:
        if isinstance(field, str):
            messages.append(field[:1024])
            continue
        if not isinstance(field, dict):
            continue
        for key in ("code", "type", "reason", "status", "status_code"):
            value = field.get(key)
            if isinstance(value, (str, int)):
                codes.add(str(value)[:80].lower())
                if str(value).lower() == "unsupported_parameter":
                    unsupported_code = True
        for key in ("param", "parameter"):
            value = field.get(key)
            if isinstance(value, str) and "reasoning" in value.lower():
                reasoning_parameter = True
        if isinstance(field.get("message"), str):
            messages.append(field["message"][:1024])
    if status is not None:
        codes.add(str(status))
    if event.get("type") == "response.refusal.done":
        return RelayError("refusal", status=status)
    description = " ".join(messages)
    lowered = description.lower()
    unsupported_reasoning = bool(
        (unsupported_code and reasoning_parameter)
        or re.search(
            r"(?:reasoning|reasoning_effort|effort).{0,100}(?:unsupported|not supported|unknown|unrecognized|invalid)",
            lowered,
        )
        or re.search(
            r"(?:unsupported|not supported|unknown|unrecognized|invalid).{0,100}(?:reasoning|reasoning_effort|effort)",
            lowered,
        )
    )
    hint = next((k for k, pattern in _HINTS.items() if re.search(pattern, description, re.I)), None)
    for category, labels in _CODES.items():
        code = next((label for label in labels.split() if label in codes), None)
        if not code:
            continue
        if hint and category in ("request", "temporary", "rate") and hint not in ("temporary", category):
            return RelayError(hint, status=status)
        transient = category == "temporary" and (status is None or status >= 500)
        terminal = event.get("type") in ("response.incomplete", "response.completed") or response.get("status") in (
            "incomplete",
            "cancelled",
        )
        return RelayError(
            category,
            code=code,
            status=status,
            retryable=transient and not terminal,
            unsupported_reasoning=unsupported_reasoning,
        )
    return RelayError(hint or "unknown", status=status, unsupported_reasoning=unsupported_reasoning)
