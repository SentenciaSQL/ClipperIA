"""Shared caption layout: PlayRes by aspect, soft-wrap, and safe bounds.

Used by ASS export so preview (Dart port) and FFmpeg burn-in share the same rules.
Font metrics are approximated (no FreeType dependency); Flutter mirrors the factors.
"""

from __future__ import annotations

from typing import Any

# Default vertical short-form canvas (also the historical PlayRes).
DEFAULT_PLAY_RES = (1080, 1920)

# Average glyph width ≈ font_size * factor (+ letter_spacing). Tuned to match
# common sans fonts closely enough that Flutter TextPainter wrapping stays aligned.
CHAR_WIDTH_FACTOR = 0.56
CHAR_WIDTH_FACTOR_BOLD = 0.62
# Overlong-word chunking uses a slightly tighter factor so chunks never exceed max_width.
SAFE_WIDTH_FACTOR = 0.98


def play_res_for_aspect(aspect_ratio: str | None) -> tuple[int, int]:
    """Return ASS PlayRes matching the clip export canvas."""
    a = (aspect_ratio or "9:16").strip().lower().replace(" ", "")
    if a in {"16:9", "16x9"}:
        return 1920, 1080
    if a in {"1:1", "1x1"}:
        return 1080, 1080
    if a in {"4:5", "4x5"}:
        return 1080, 1350
    # 9:16 and unknown → vertical
    return 1080, 1920


def estimate_char_width(font_size: float, *, bold: bool = False, letter_spacing: float = 0.0) -> float:
    factor = CHAR_WIDTH_FACTOR_BOLD if bold else CHAR_WIDTH_FACTOR
    return max(1.0, float(font_size) * factor + float(letter_spacing))


def measure_text_width(
    text: str,
    font_size: float,
    *,
    bold: bool = False,
    letter_spacing: float = 0.0,
) -> float:
    if not text:
        return 0.0
    cw = estimate_char_width(font_size, bold=bold, letter_spacing=letter_spacing)
    # Spaces are a bit narrower; CJK roughly square — keep simple for Latin clipping UI.
    width = 0.0
    for ch in text:
        if ch == " ":
            width += cw * 0.35
        else:
            width += cw
    return width


def soft_wrap_lines(
    text: str,
    max_width: float,
    font_size: float,
    *,
    bold: bool = False,
    letter_spacing: float = 0.0,
    max_lines: int | None = None,
) -> list[str]:
    """Word-wrap ``text`` to ``max_width`` (PlayRes px). Never prefer shrinking font size.

    Long words that exceed max_width are split into character chunks (no mid-canvas overflow).
    ``max_lines`` is a soft preference; if more lines are required to keep width, they are allowed
    up to a hard ceiling so export never truncates with ellipsis.
    """
    cleaned = (text or "").replace("\r\n", "\n").replace("\r", "\n").strip()
    if not cleaned:
        return [""]

    hard_cap = 24
    preferred = int(max_lines) if max_lines and max_lines > 0 else hard_cap
    line_limit = max(preferred, hard_cap)

    usable = max(8.0, float(max_width) * SAFE_WIDTH_FACTOR)
    paragraphs = cleaned.split("\n")
    lines: list[str] = []

    for para in paragraphs:
        words = [w for w in para.split(" ") if w != ""] or [""]
        current = ""
        for word in words:
            chunks = _split_overlong_word(
                word, usable, font_size, bold=bold, letter_spacing=letter_spacing
            )
            for chunk in chunks:
                candidate = chunk if not current else f"{current} {chunk}"
                if measure_text_width(
                    candidate, font_size, bold=bold, letter_spacing=letter_spacing
                ) <= usable:
                    current = candidate
                else:
                    if current:
                        lines.append(current)
                    current = chunk
        if current or not lines:
            lines.append(current)

    if len(lines) > line_limit:
        # Keep full content: join overflow into last allowed line rather than drop words.
        head = lines[: line_limit - 1]
        tail = " ".join(lines[line_limit - 1 :])
        lines = head + [tail]
    return lines or [""]


def _split_overlong_word(
    word: str,
    max_width: float,
    font_size: float,
    *,
    bold: bool,
    letter_spacing: float,
) -> list[str]:
    if measure_text_width(word, font_size, bold=bold, letter_spacing=letter_spacing) <= max_width:
        return [word]
    chunks: list[str] = []
    buf = ""
    for ch in word:
        trial = buf + ch
        if measure_text_width(trial, font_size, bold=bold, letter_spacing=letter_spacing) <= max_width:
            buf = trial
        else:
            if buf:
                chunks.append(buf)
            buf = ch
    if buf:
        chunks.append(buf)
    return chunks or [word]


def effect_inset(style: dict[str, Any]) -> float:
    """Extra pixels needed so outline/shadow/padding are not clipped."""
    outline = float(style.get("outline") or 0)
    shadow = float(style.get("shadow") or 0)
    padding = float(style.get("padding") or 0)
    return outline + shadow + padding


def resolve_box_width(
    style: dict[str, Any],
    play_res_x: int,
) -> float:
    """Effective caption box width in PlayRes X units (inside safe side insets)."""
    inset = effect_inset(style)
    margin_l = float(style.get("margin_l") or 40)
    margin_r = float(style.get("margin_r") or 40)
    usable_canvas = max(32.0, play_res_x - margin_l - margin_r - 2 * inset)
    max_width = float(style.get("max_width") or play_res_x)
    # Relative max_width_norm (0–1) wins when set
    if style.get("max_width_norm") is not None:
        max_width = float(style["max_width_norm"]) * play_res_x
    return max(32.0, min(max_width, usable_canvas))


def clamp_position(
    pos_x: float | None,
    pos_y: float | None,
    *,
    box_width: float,
    box_height: float,
    play_res_x: int,
    play_res_y: int,
    inset: float,
) -> tuple[float | None, float | None]:
    """Clamp absolute caption anchor (center-x, top-y) inside the safe canvas."""
    if pos_x is None or pos_y is None:
        return pos_x, pos_y
    half = box_width / 2.0
    min_x = inset + half
    max_x = play_res_x - inset - half
    min_y = inset
    max_y = max(inset, play_res_y - inset - box_height)
    if max_x < min_x:
        cx = play_res_x / 2.0
    else:
        cx = min(max(float(pos_x), min_x), max_x)
    cy = min(max(float(pos_y), min_y), max_y)
    return cx, cy


def layout_caption_text(
    text: str,
    style: dict[str, Any],
    *,
    aspect_ratio: str | None = None,
) -> dict[str, Any]:
    """Compute wrap + clamped position for one caption string."""
    play_x, play_y = play_res_for_aspect(aspect_ratio)
    bold = bool(style.get("bold")) or int(style.get("font_weight") or 400) >= 600
    font_size = float(style.get("font_size") or 48)
    letter_spacing = float(style.get("letter_spacing") or 0)
    box_w = resolve_box_width(style, play_x)
    lines = soft_wrap_lines(
        text,
        box_w,
        font_size,
        bold=bold,
        letter_spacing=letter_spacing,
        max_lines=int(style.get("max_lines") or 8),
    )
    line_spacing = float(style.get("line_spacing") or 1.15)
    box_h = max(font_size, len(lines) * font_size * line_spacing) + 2 * float(
        style.get("padding") or 0
    )
    inset = effect_inset(style)
    pos_x, pos_y = clamp_position(
        style.get("pos_x"),
        style.get("pos_y"),
        box_width=box_w,
        box_height=box_h,
        play_res_x=play_x,
        play_res_y=play_y,
        inset=inset,
    )
    return {
        "play_res_x": play_x,
        "play_res_y": play_y,
        "box_width": box_w,
        "box_height": box_h,
        "lines": lines,
        "wrapped_text": "\n".join(lines),
        "ass_text": r"\N".join(lines),
        "pos_x": pos_x,
        "pos_y": pos_y,
        "inset": inset,
        "margin_l": max(float(style.get("margin_l") or 40), inset),
        "margin_r": max(float(style.get("margin_r") or 40), inset),
        "margin_v": max(float(style.get("margin_v") or 80), inset),
    }
