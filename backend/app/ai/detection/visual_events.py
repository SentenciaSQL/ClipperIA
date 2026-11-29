"""Lightweight visual change detection via OpenCV frame sampling."""

from __future__ import annotations

import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Callable

import numpy as np

from app.core.logging import get_logger

logger = get_logger(__name__)


def detect_visual_changes(
    video_path: Path,
    *,
    sample_fps: float | None = None,
    threshold: float = 18.0,
    max_samples: int = 480,
    progress: Callable[[float, str], None] | None = None,
) -> list[dict[str, Any]]:
    """
    Detect scene/motion spikes by sparse grayscale frame sampling.

    Uses OpenCV when available; otherwise returns an empty list with a warning.
    Seeks by frame index instead of decoding every frame (critical for long 4K).
    """
    try:
        import cv2
    except ImportError:
        logger.warning("opencv_not_installed_skipping_visual_detection")
        return []

    capture = cv2.VideoCapture(str(video_path))
    if not capture.isOpened():
        return []

    fps = float(capture.get(cv2.CAP_PROP_FPS) or 30.0)
    frame_count = int(capture.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
    duration = (frame_count / fps) if fps > 0 and frame_count > 0 else 0.0

    # Adaptive sampling: denser for short clips, sparse for long videos.
    if sample_fps is None:
        if duration <= 0:
            sample_fps = 0.5
        elif duration <= 120:
            sample_fps = 1.0
        elif duration <= 600:
            sample_fps = 0.35
        else:
            sample_fps = 0.2

    step = max(1, int(round(fps / max(sample_fps, 0.05))))
    if frame_count > 0:
        estimated = max(1, frame_count // step)
        if estimated > max_samples:
            step = max(1, frame_count // max_samples)

    prev = None
    events: list[dict[str, Any]] = []
    sampled = 0
    frame_idx = 0
    total_steps = max(1, (frame_count // step) if frame_count > 0 else max_samples)

    while True:
        if frame_count > 0 and frame_idx >= frame_count:
            break
        capture.set(cv2.CAP_PROP_POS_FRAMES, frame_idx)
        ok, frame = capture.read()
        if not ok:
            break

        gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
        gray = cv2.resize(gray, (160, 90))
        timestamp = frame_idx / fps if fps > 0 else float(sampled)
        if prev is not None:
            diff = float(np.mean(cv2.absdiff(gray, prev)))
            if diff >= threshold:
                events.append(
                    {
                        "start": max(0.0, timestamp - 0.5),
                        "end": timestamp + 0.5,
                        "score": min(1.0, diff / (threshold * 2)),
                        "kind": "visual_change",
                        "diff": diff,
                    }
                )
        prev = gray
        sampled += 1
        if progress and sampled % 10 == 0:
            progress(min(99.0, (sampled / total_steps) * 100.0), "visual_events")
        if sampled >= max_samples:
            break
        frame_idx += step

    capture.release()
    logger.info(
        "visual_events_detected",
        count=len(events),
        samples=sampled,
        sample_fps=sample_fps,
        step=step,
        path=str(video_path),
    )
    return events


def extract_scene_boundaries_with_ffmpeg(video_path: Path) -> list[float]:
    """Optional PySceneDetect-free fallback using ffmpeg scene filter metadata."""
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None:
        return []
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "scenes.txt"
        cmd = [
            ffmpeg,
            "-hide_banner",
            "-i",
            str(video_path),
            "-filter:v",
            "select='gt(scene,0.4)',showinfo",
            "-f",
            "null",
            "-",
        ]
        proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
        times: list[float] = []
        for line in (proc.stderr or "").splitlines():
            if "pts_time:" in line:
                try:
                    part = line.split("pts_time:")[1].split(" ")[0]
                    times.append(float(part))
                except (IndexError, ValueError):
                    continue
        out.write_text("\n".join(str(t) for t in times), encoding="utf-8")
        return times
