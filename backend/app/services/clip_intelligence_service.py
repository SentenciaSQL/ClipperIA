"""AI Clip Intelligence orchestration: rules, analysis, scoring, candidates."""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any, Callable
from uuid import uuid4

from sqlalchemy.orm import Session

from app.ai.detection.audio_intensity import analyze_audio_intensity
from app.ai.detection.visual_events import detect_visual_changes
from app.ai.providers.registry import ProviderRegistry
from app.core.config import Settings, get_settings
from app.core.logging import get_logger
from app.media.audio import extract_wav_mono_16k
from app.repositories.clip_intelligence_repository import ClipIntelligenceRepository
from app.repositories.media_repository import MediaRepository
from app.repositories.transcript_repository import TranscriptRepository
from app.services.clip_intelligence_presets import DEFAULT_ANALYSIS_CONFIG, PRESET_RULES
from app.services.clip_service import ClipService
from app.services.transcription_service import TranscriptionService
from app.workers.job_manager import job_manager

logger = get_logger(__name__)


class ClipIntelligenceService:
    def __init__(self, db: Session, settings: Settings | None = None) -> None:
        self._db = db
        self._settings = settings or get_settings()
        self._repo = ClipIntelligenceRepository(db)
        self._media = MediaRepository(db)
        self._transcripts = TranscriptRepository(db)
        self._providers = ProviderRegistry(self._settings)

    # ------------------------------------------------------------------ rules
    def ensure_preset_rules(self) -> list[dict[str, Any]]:
        for preset in PRESET_RULES:
            existing = self._repo.get_rule_by_slug(preset["slug"])
            if existing is None:
                self._repo.create_rule(
                    slug=preset["slug"],
                    name=preset["name"],
                    description=preset.get("description"),
                    category=preset["category"],
                    kind="preset",
                    instruction=preset["instruction"],
                    indicators_json=list(preset.get("indicators") or []),
                    weight=float(preset.get("weight") or 1.0),
                    min_score=float(preset.get("min_score") or 60.0),
                    min_duration_seconds=float(preset.get("min_duration_seconds") or 8.0),
                    max_duration_seconds=float(preset.get("max_duration_seconds") or 45.0),
                    is_active=True,
                    is_system=True,
                )
            else:
                # Keep system metadata in sync but preserve user toggles/weights.
                existing.name = preset["name"]
                existing.description = preset.get("description")
                existing.category = preset["category"]
                existing.instruction = preset["instruction"]
                existing.indicators_json = list(preset.get("indicators") or [])
                existing.is_system = True
                self._repo.save_rule(existing)
        return [ClipIntelligenceRepository.serialize_rule(r) for r in self._repo.list_rules()]

    def list_rules(self, *, kind: str | None = None, active_only: bool = False) -> list[dict[str, Any]]:
        self.ensure_preset_rules()
        rows = self._repo.list_rules(kind=kind, active_only=active_only)
        return [ClipIntelligenceRepository.serialize_rule(r) for r in rows]

    def create_custom_rule(self, body: dict[str, Any]) -> dict[str, Any]:
        name = str(body.get("name") or "").strip()
        instruction = str(body.get("instruction") or "").strip()
        if not name or not instruction:
            raise ValueError("name and instruction are required")
        slug_base = re.sub(r"[^a-z0-9]+", "_", name.lower()).strip("_") or "custom_rule"
        slug = f"custom_{slug_base}_{uuid4().hex[:8]}"
        row = self._repo.create_rule(
            slug=slug,
            name=name,
            description=body.get("description"),
            category=str(body.get("category") or name),
            kind="custom",
            instruction=instruction,
            indicators_json=list(body.get("indicators") or []),
            weight=float(body.get("weight") or 1.0),
            min_score=float(body.get("min_score") or 60.0),
            min_duration_seconds=float(body.get("min_duration_seconds") or 8.0),
            max_duration_seconds=float(body.get("max_duration_seconds") or 45.0),
            include_terms_json=list(body.get("include_terms") or []),
            exclude_terms_json=list(body.get("exclude_terms") or []),
            is_active=bool(body.get("is_active", True)),
            is_system=False,
            config_json=body.get("config") if isinstance(body.get("config"), dict) else {},
        )
        return ClipIntelligenceRepository.serialize_rule(row)

    def update_rule(self, rule_id: str, body: dict[str, Any]) -> dict[str, Any]:
        row = self._repo.get_rule(rule_id)
        if row is None:
            raise LookupError("Rule not found")
        for key, attr in (
            ("name", "name"),
            ("description", "description"),
            ("category", "category"),
            ("instruction", "instruction"),
        ):
            if key in body and body[key] is not None:
                setattr(row, attr, body[key])
        if "indicators" in body:
            row.indicators_json = list(body.get("indicators") or [])
        if "include_terms" in body:
            row.include_terms_json = list(body.get("include_terms") or [])
        if "exclude_terms" in body:
            row.exclude_terms_json = list(body.get("exclude_terms") or [])
        if "weight" in body and body["weight"] is not None:
            row.weight = float(body["weight"])
        if "min_score" in body and body["min_score"] is not None:
            row.min_score = float(body["min_score"])
        if "min_duration_seconds" in body and body["min_duration_seconds"] is not None:
            row.min_duration_seconds = float(body["min_duration_seconds"])
        if "max_duration_seconds" in body and body["max_duration_seconds"] is not None:
            row.max_duration_seconds = float(body["max_duration_seconds"])
        if "is_active" in body and body["is_active"] is not None:
            row.is_active = bool(body["is_active"])
        if "config" in body and isinstance(body["config"], dict):
            row.config_json = body["config"]
        return ClipIntelligenceRepository.serialize_rule(self._repo.save_rule(row))

    def duplicate_rule(self, rule_id: str, *, new_name: str | None = None) -> dict[str, Any]:
        row = self._repo.get_rule(rule_id)
        if row is None:
            raise LookupError("Rule not found")
        name = (new_name or f"{row.name} copy").strip()
        return self.create_custom_rule(
            {
                "name": name,
                "description": row.description,
                "category": row.category,
                "instruction": row.instruction,
                "indicators": row.indicators_json or [],
                "weight": row.weight,
                "min_score": row.min_score,
                "min_duration_seconds": row.min_duration_seconds,
                "max_duration_seconds": row.max_duration_seconds,
                "include_terms": row.include_terms_json or [],
                "exclude_terms": row.exclude_terms_json or [],
                "is_active": row.is_active,
                "config": row.config_json or {},
            }
        )

    def delete_rule(self, rule_id: str) -> None:
        row = self._repo.get_rule(rule_id)
        if row is None:
            raise LookupError("Rule not found")
        if row.is_system:
            raise ValueError("System preset rules cannot be deleted; deactivate them instead")
        self._repo.delete_rule(row)

    def default_config(self) -> dict[str, Any]:
        status = self._providers.status()
        return {
            **DEFAULT_ANALYSIS_CONFIG,
            "ai_provider": status,
        }

    # --------------------------------------------------------------- analysis
    def list_runs(self, *, media_asset_id: str | None = None) -> list[dict[str, Any]]:
        return [
            ClipIntelligenceRepository.serialize_run(r)
            for r in self._repo.list_runs(media_asset_id=media_asset_id)
        ]

    def get_run(self, run_id: str) -> dict[str, Any] | None:
        row = self._repo.get_run(run_id)
        if row is None:
            return None
        payload = ClipIntelligenceRepository.serialize_run(row)
        payload["candidates"] = [
            ClipIntelligenceRepository.serialize_candidate(c)
            for c in self._repo.list_candidates(run_id=run_id)
        ]
        return payload

    def enqueue_analysis(
        self,
        media_asset_id: str,
        *,
        config: dict[str, Any] | None = None,
        rule_ids: list[str] | None = None,
    ) -> dict[str, Any]:
        asset = self._media.get(media_asset_id)
        if asset is None:
            raise LookupError("Media asset not found")
        self.ensure_preset_rules()
        cfg = {**DEFAULT_ANALYSIS_CONFIG, **(config or {})}
        if rule_ids is None:
            rule_ids = [r.id for r in self._repo.list_rules(active_only=True)]
        run = self._repo.create_run(
            media_asset_id=media_asset_id,
            project_id=asset.project_id,
            status="queued",
            stage="queued",
            progress=0.0,
            config_json=cfg,
            rule_ids_json=rule_ids,
        )
        job = job_manager.enqueue(
            job_type="clip_intelligence_analyze",
            project_id=asset.project_id,
            source_ref=run.id,
            payload={"run_id": run.id, "media_asset_id": media_asset_id},
        )
        run.job_id = job.id
        self._repo.save_run(run)
        from app.repositories.job_repository import JobRepository

        return {
            "run": ClipIntelligenceRepository.serialize_run(run),
            "job": JobRepository.serialize(job),
        }

    def analyze_run(
        self,
        run_id: str,
        *,
        progress: Callable[[float, str], None] | None = None,
    ) -> dict[str, Any]:
        run = self._repo.get_run(run_id)
        if run is None:
            raise LookupError("Analysis run not found")
        asset = self._media.get(run.media_asset_id)
        if asset is None:
            raise LookupError("Media asset not found")

        def report(value: float, stage: str) -> None:
            run.progress = float(value)
            run.stage = stage
            run.status = "running"
            self._repo.save_run(run)
            if progress:
                progress(value, stage)

        try:
            cfg = {**DEFAULT_ANALYSIS_CONFIG, **(run.config_json or {})}
            report(3, "preparing_video")

            # 1) Transcript reuse
            report(8, "transcription")
            transcript = self._transcripts.latest_for_media(asset.id)
            if transcript is None or not (transcript.full_text or "").strip():
                TranscriptionService(self._db, self._settings).transcribe_asset(
                    asset.id,
                    progress=lambda v, s: report(8 + (v / 100.0) * 18, f"transcription:{s}"),
                )
                transcript = self._transcripts.latest_for_media(asset.id)
            if transcript is None:
                raise ValueError("Transcript unavailable")

            segments = (transcript.segments_json or {}).get("segments") or []
            if not segments and transcript.full_text:
                segments = [{"start": 0.0, "end": float(asset.duration_seconds or 30), "text": transcript.full_text}]

            # 2) Optional audio evidence
            intensity: list[dict[str, Any]] = []
            if bool(cfg.get("enable_audio_analysis", True)):
                report(28, "audio_analysis")
                wav = self._settings.cache_dir / "audio" / f"{asset.id}.wav"
                if not wav.is_file():
                    extract_wav_mono_16k(Path(asset.file_path), wav)
                intensity = analyze_audio_intensity(wav)

            # 3) Optional visual evidence
            visual: list[dict[str, Any]] = []
            if bool(cfg.get("enable_visual_analysis", False)):
                report(36, "visual_analysis")
                visual = detect_visual_changes(Path(asset.file_path))

            # 4) Active rules
            report(42, "loading_rules")
            rule_ids = list(run.rule_ids_json or [])
            rules = []
            for rid in rule_ids:
                row = self._repo.get_rule(str(rid))
                if row is not None and row.is_active:
                    rules.append(row)
            if not rules:
                rules = self._repo.list_rules(active_only=True)
            if not rules:
                raise ValueError("No active rules selected")

            # 5) Chunked semantic evaluation
            report(48, "semantic_analysis")
            chunks = self._build_overlapping_chunks(
                segments,
                chunk_seconds=float(cfg.get("chunk_seconds") or 45.0),
                overlap_seconds=float(cfg.get("chunk_overlap_seconds") or 10.0),
            )
            raw_moments: list[dict[str, Any]] = []
            for index, chunk in enumerate(chunks):
                pct = 48 + ((index + 1) / max(1, len(chunks))) * 30
                report(pct, f"semantic_analysis:chunk_{index + 1}_of_{len(chunks)}")
                raw_moments.extend(
                    self._evaluate_chunk_with_rules(
                        chunk=chunk,
                        rules=rules,
                        full_duration=float(asset.duration_seconds or 0),
                    )
                )

            # 6) Scoring + interval snap + dedupe
            report(82, "classification")
            scored = [
                self._score_candidate(
                    moment=m,
                    rules=rules,
                    intensity=intensity,
                    visual=visual,
                    segments=segments,
                    cfg=cfg,
                )
                for m in raw_moments
            ]
            scored = [c for c in scored if c is not None]
            scored = self._deduplicate(scored, iou_threshold=0.45)
            scored.sort(key=lambda c: c["score"], reverse=True)
            max_candidates = int(cfg.get("max_candidates") or 20)
            min_score = float(cfg.get("min_score") or 60.0)
            scored = [c for c in scored if c["score"] >= min_score][:max_candidates]

            # 7) Persist candidates
            report(92, "consolidating_candidates")
            self._repo.delete_candidates_for_run(run.id)
            saved = []
            for cand in scored:
                row = self._repo.create_candidate(
                    run_id=run.id,
                    media_asset_id=asset.id,
                    title=cand["title"],
                    categories_json=cand["categories"],
                    rule_ids_json=cand["rule_ids"],
                    score=cand["score"],
                    start_seconds=cand["start_seconds"],
                    end_seconds=cand["end_seconds"],
                    transcript_excerpt=cand.get("transcript_excerpt"),
                    explanation=cand.get("explanation"),
                    evidence_json=cand.get("evidence"),
                    score_breakdown_json=cand.get("score_breakdown"),
                    status="detected",
                )
                saved.append(ClipIntelligenceRepository.serialize_candidate(row))

            run.status = "completed"
            run.stage = "completed"
            run.progress = 100.0
            run.summary_json = {
                "candidate_count": len(saved),
                "chunk_count": len(chunks),
                "rule_count": len(rules),
                "audio_enabled": bool(cfg.get("enable_audio_analysis", True)),
                "visual_enabled": bool(cfg.get("enable_visual_analysis", False)),
            }
            run.error_message = None
            self._repo.save_run(run)
            report(100, "completed")
            return {
                "run": ClipIntelligenceRepository.serialize_run(run),
                "candidates": saved,
            }
        except Exception as exc:  # noqa: BLE001
            run.status = "failed"
            run.stage = "failed"
            run.error_message = str(exc)
            self._repo.save_run(run)
            logger.exception("clip_intelligence_analyze_failed", run_id=run_id)
            raise

    # ------------------------------------------------------------- candidates
    def list_candidates(
        self,
        *,
        run_id: str | None = None,
        media_asset_id: str | None = None,
        status: str | None = None,
    ) -> list[dict[str, Any]]:
        return [
            ClipIntelligenceRepository.serialize_candidate(c)
            for c in self._repo.list_candidates(
                run_id=run_id, media_asset_id=media_asset_id, status=status
            )
        ]

    def update_candidate(self, candidate_id: str, body: dict[str, Any]) -> dict[str, Any]:
        row = self._repo.get_candidate(candidate_id)
        if row is None:
            raise LookupError("Candidate not found")
        if "title" in body and body["title"] is not None:
            row.title = str(body["title"]).strip() or row.title
        if "categories" in body:
            row.categories_json = list(body.get("categories") or [])
        if "status" in body and body["status"] is not None:
            row.status = str(body["status"])
        if "start_seconds" in body and body["start_seconds"] is not None:
            row.start_seconds = float(body["start_seconds"])
        if "end_seconds" in body and body["end_seconds"] is not None:
            row.end_seconds = float(body["end_seconds"])
        if row.end_seconds <= row.start_seconds:
            raise ValueError("end_seconds must be greater than start_seconds")
        if "explanation" in body:
            row.explanation = body.get("explanation")
        return ClipIntelligenceRepository.serialize_candidate(self._repo.save_candidate(row))

    def delete_candidate(self, candidate_id: str) -> None:
        row = self._repo.get_candidate(candidate_id)
        if row is None:
            raise LookupError("Candidate not found")
        self._repo.delete_candidate(row)

    def send_to_editor(
        self,
        candidate_id: str,
        *,
        aspect_ratio: str = "9:16",
    ) -> dict[str, Any]:
        row = self._repo.get_candidate(candidate_id)
        if row is None:
            raise LookupError("Candidate not found")
        clip = ClipService(self._db, self._settings).create_from_range(
            media_asset_id=row.media_asset_id,
            start_seconds=float(row.start_seconds),
            end_seconds=float(row.end_seconds),
            title=row.title,
            aspect_ratio=aspect_ratio,
        )
        row.clip_id = clip["id"]
        row.status = "sent_to_editor"
        self._repo.save_candidate(row)
        return {
            "candidate": ClipIntelligenceRepository.serialize_candidate(row),
            "clip": clip,
        }

    def send_many_to_editor(
        self,
        candidate_ids: list[str],
        *,
        aspect_ratio: str = "9:16",
    ) -> dict[str, Any]:
        created = []
        for cid in candidate_ids:
            created.append(self.send_to_editor(cid, aspect_ratio=aspect_ratio))
        return {"count": len(created), "items": created}

    # --------------------------------------------------------------- helpers
    def _build_overlapping_chunks(
        self,
        segments: list[dict[str, Any]],
        *,
        chunk_seconds: float,
        overlap_seconds: float,
    ) -> list[dict[str, Any]]:
        if not segments:
            return []
        chunks: list[dict[str, Any]] = []
        i = 0
        n = len(segments)
        while i < n:
            start = float(segments[i].get("start") or 0.0)
            end_limit = start + max(15.0, chunk_seconds)
            j = i
            bucket: list[dict[str, Any]] = []
            while j < n:
                seg = segments[j]
                seg_end = float(seg.get("end") or seg.get("start") or 0.0)
                if bucket and seg_end > end_limit:
                    break
                bucket.append(seg)
                j += 1
            if not bucket:
                bucket = [segments[i]]
                j = i + 1
            text = " ".join(str(s.get("text") or "").strip() for s in bucket).strip()
            chunks.append(
                {
                    "start": float(bucket[0].get("start") or 0.0),
                    "end": float(bucket[-1].get("end") or bucket[0].get("start") or 0.0),
                    "text": text,
                    "segments": bucket,
                }
            )
            if j >= n:
                break
            # Step forward with overlap: find first segment after (start + chunk - overlap)
            advance_to = start + max(5.0, chunk_seconds - overlap_seconds)
            next_i = j
            for k in range(i + 1, j + 1):
                if float(segments[k].get("start") or 0.0) >= advance_to:
                    next_i = k
                    break
            if next_i <= i:
                next_i = i + 1
            i = next_i
        return chunks

    def _evaluate_chunk_with_rules(
        self,
        *,
        chunk: dict[str, Any],
        rules: list[Any],
        full_duration: float,
    ) -> list[dict[str, Any]]:
        text = (chunk.get("text") or "").strip()
        if len(text) < 20:
            return []
        rule_payload = [
            {
                "id": r.id,
                "slug": r.slug,
                "name": r.name,
                "category": r.category,
                "instruction": r.instruction,
                "min_score": r.min_score,
                "min_duration_seconds": r.min_duration_seconds,
                "max_duration_seconds": r.max_duration_seconds,
                "include_terms": r.include_terms_json or [],
                "exclude_terms": r.exclude_terms_json or [],
            }
            for r in rules
        ]
        prompt = (
            "You are an AI clipping assistant. Analyze the transcript chunk and return JSON only.\n"
            "Find moments that match the active rules by meaning, not only literal keyword matches.\n"
            "Do not invent quotes or controversy. Keep enough context for a standalone clip.\n"
            "Schema: {\"moments\":[{\"rule_ids\":[\"...\"],\"categories\":[\"...\"],\"title\":\"...\","
            "\"start\":0.0,\"end\":0.0,\"score\":0-100,\"excerpt\":\"...\","
            "\"explanation\":\"...\"}]}\n"
            f"Chunk window: {chunk['start']:.2f}-{chunk['end']:.2f} seconds.\n"
            f"Media duration hint: {full_duration:.2f}.\n"
            f"Active rules:\n{json.dumps(rule_payload, ensure_ascii=False)}\n\n"
            f"Transcript chunk:\n{text}\n"
        )
        try:
            _provider_name, llm = self._providers.get_llm()
            result = llm.analyze_segments(prompt, temperature=0.15)
            moments = result.get("moments") if isinstance(result, dict) else None
            if not isinstance(moments, list):
                moments = []
            cleaned = []
            for moment in moments:
                if not isinstance(moment, dict):
                    continue
                start = float(moment.get("start") or chunk["start"])
                end = float(moment.get("end") or chunk["end"])
                start = max(float(chunk["start"]), min(start, float(chunk["end"])))
                end = max(start + 1.0, min(end, float(chunk["end"])))
                cleaned.append(
                    {
                        "rule_ids": [str(x) for x in (moment.get("rule_ids") or [])],
                        "categories": [str(x) for x in (moment.get("categories") or [])],
                        "title": str(moment.get("title") or "Clip moment").strip()[:255],
                        "start": start,
                        "end": end,
                        "score": float(moment.get("score") or 0),
                        "excerpt": str(moment.get("excerpt") or text[:400]),
                        "explanation": str(moment.get("explanation") or ""),
                        "source": "llm",
                    }
                )
            if cleaned:
                return cleaned
        except Exception as exc:  # noqa: BLE001
            logger.warning("clip_intelligence_llm_chunk_failed", error=str(exc))

        return self._heuristic_moments(chunk=chunk, rules=rules)

    def _heuristic_moments(self, *, chunk: dict[str, Any], rules: list[Any]) -> list[dict[str, Any]]:
        text = (chunk.get("text") or "").lower()
        moments: list[dict[str, Any]] = []
        for rule in rules:
            needles = [str(x).lower() for x in (rule.indicators_json or [])]
            needles.extend([str(x).lower() for x in (rule.include_terms_json or [])])
            hits = [n for n in needles if n and n in text]
            excluded = [str(x).lower() for x in (rule.exclude_terms_json or []) if str(x).lower() in text]
            if excluded:
                continue
            if not hits and rule.kind == "custom":
                # For custom rules without include terms, keep a weak candidate when instruction tokens appear.
                tokens = [t for t in re.findall(r"[a-zA-Záéíóúñ]{4,}", rule.instruction.lower()) if t not in {"encuentra", "detecta", "moments", "momentos", "where", "donde"}]
                hits = [t for t in tokens[:8] if t in text]
            if not hits:
                continue
            score = min(92.0, 55.0 + 8.0 * len(hits) + 5.0 * float(rule.weight or 1.0))
            moments.append(
                {
                    "rule_ids": [rule.id],
                    "categories": [rule.category],
                    "title": f"{rule.category}: {hits[0]}",
                    "start": float(chunk["start"]),
                    "end": float(chunk["end"]),
                    "score": score,
                    "excerpt": (chunk.get("text") or "")[:400],
                    "explanation": (
                        f"Heuristic match for rule '{rule.name}' using contextual terms: {', '.join(hits[:5])}."
                    ),
                    "source": "heuristic",
                }
            )
        return moments

    def _score_candidate(
        self,
        *,
        moment: dict[str, Any],
        rules: list[Any],
        intensity: list[dict[str, Any]],
        visual: list[dict[str, Any]],
        segments: list[dict[str, Any]],
        cfg: dict[str, Any],
    ) -> dict[str, Any] | None:
        rule_map = {r.id: r for r in rules}
        rule_ids = [rid for rid in moment.get("rule_ids") or [] if rid in rule_map]
        if not rule_ids:
            # Map by category name if model returned categories only.
            cats = {str(c).lower() for c in (moment.get("categories") or [])}
            rule_ids = [r.id for r in rules if r.category.lower() in cats or r.name.lower() in cats]
        if not rule_ids:
            return None

        matched_rules = [rule_map[rid] for rid in rule_ids if rid in rule_map]
        start, end = self._snap_to_segments(
            float(moment.get("start") or 0.0),
            float(moment.get("end") or 0.0),
            segments,
            min_duration=min(r.min_duration_seconds for r in matched_rules),
            max_duration=max(r.max_duration_seconds for r in matched_rules),
            global_min=float(cfg.get("min_duration_seconds") or 8.0),
            global_max=float(cfg.get("max_duration_seconds") or 45.0),
        )
        if end - start < 3:
            return None

        semantic = max(0.0, min(100.0, float(moment.get("score") or 0.0)))
        audio = self._window_metric(intensity, start, end, key="intensity") * 100.0
        visual_score = self._window_metric(visual, start, end, key="score") * 100.0
        weight = sum(float(r.weight or 1.0) for r in matched_rules) / max(1, len(matched_rules))
        rule_floor = max(float(r.min_score) for r in matched_rules)

        # Explainable blend: semantic dominates; audio/visual are supporting evidence only.
        score = (
            0.70 * semantic
            + 0.15 * audio
            + 0.10 * visual_score
            + 0.05 * min(100.0, 50.0 * weight)
        )
        score = max(0.0, min(100.0, score * (0.92 + 0.08 * weight)))
        if score < max(float(cfg.get("min_score") or 60.0), rule_floor * 0.9):
            return None

        categories = list(dict.fromkeys([*(moment.get("categories") or []), *[r.category for r in matched_rules]]))
        excerpt = str(moment.get("excerpt") or self._excerpt(segments, start, end) or "")
        return {
            "title": str(
                moment.get("title") or (categories[0] if categories else "Clip moment")
            )[:255],
            "categories": categories,
            "rule_ids": [r.id for r in matched_rules],
            "score": round(score, 2),
            "start_seconds": round(start, 3),
            "end_seconds": round(end, 3),
            "transcript_excerpt": excerpt[:800],
            "explanation": str(moment.get("explanation") or "Selected by active clip intelligence rules."),
            "evidence": {
                "source": moment.get("source") or "unknown",
                "audio_intensity": round(audio, 2),
                "visual_score": round(visual_score, 2),
                "matched_rules": [r.name for r in matched_rules],
            },
            "score_breakdown": {
                "semantic": round(semantic, 2),
                "audio": round(audio, 2),
                "visual": round(visual_score, 2),
                "rule_weight": round(weight, 3),
                "formula": "0.70*semantic + 0.15*audio + 0.10*visual + 0.05*weight_boost",
            },
        }

    def _snap_to_segments(
        self,
        start: float,
        end: float,
        segments: list[dict[str, Any]],
        *,
        min_duration: float,
        max_duration: float,
        global_min: float,
        global_max: float,
    ) -> tuple[float, float]:
        if end <= start:
            end = start + max(global_min, min_duration)
        min_d = max(global_min, min_duration)
        max_d = max(min_d, min(global_max, max_duration))
        if segments:
            # Expand to covering speech segments.
            covering = [
                s
                for s in segments
                if float(s.get("end") or 0) >= start and float(s.get("start") or 0) <= end
            ]
            if covering:
                start = float(covering[0].get("start") or start)
                end = float(covering[-1].get("end") or end)
            # Prefer boundaries on segment edges
            starts = [float(s.get("start") or 0) for s in segments]
            ends = [float(s.get("end") or 0) for s in segments]
            start = min(starts, key=lambda x: abs(x - start)) if starts else start
            end = min(ends, key=lambda x: abs(x - end)) if ends else end
        if end - start < min_d:
            end = start + min_d
        if end - start > max_d:
            end = start + max_d
        return max(0.0, start), max(start + 1.0, end)

    def _deduplicate(self, candidates: list[dict[str, Any]], *, iou_threshold: float) -> list[dict[str, Any]]:
        kept: list[dict[str, Any]] = []
        for cand in sorted(candidates, key=lambda c: c["score"], reverse=True):
            merged = False
            for existing in kept:
                if self._iou(cand, existing) >= iou_threshold:
                    # Consolidate categories/rules into the stronger candidate.
                    existing["categories"] = list(
                        dict.fromkeys([*existing.get("categories", []), *cand.get("categories", [])])
                    )
                    existing["rule_ids"] = list(
                        dict.fromkeys([*existing.get("rule_ids", []), *cand.get("rule_ids", [])])
                    )
                    if cand["score"] > existing["score"]:
                        existing.update(
                            {
                                "title": cand["title"],
                                "score": cand["score"],
                                "start_seconds": cand["start_seconds"],
                                "end_seconds": cand["end_seconds"],
                                "transcript_excerpt": cand.get("transcript_excerpt"),
                                "explanation": cand.get("explanation"),
                                "evidence": cand.get("evidence"),
                                "score_breakdown": cand.get("score_breakdown"),
                            }
                        )
                    merged = True
                    break
            if not merged:
                kept.append(cand)
        return kept

    @staticmethod
    def _iou(a: dict[str, Any], b: dict[str, Any]) -> float:
        start = max(float(a["start_seconds"]), float(b["start_seconds"]))
        end = min(float(a["end_seconds"]), float(b["end_seconds"]))
        inter = max(0.0, end - start)
        if inter <= 0:
            return 0.0
        union = (
            (float(a["end_seconds"]) - float(a["start_seconds"]))
            + (float(b["end_seconds"]) - float(b["start_seconds"]))
            - inter
        )
        return inter / union if union > 0 else 0.0

    @staticmethod
    def _window_metric(rows: list[dict[str, Any]], start: float, end: float, *, key: str) -> float:
        values = [
            float(r.get(key) or 0.0)
            for r in rows
            if float(r.get("end") or 0) >= start and float(r.get("start") or 0) <= end
        ]
        if not values:
            return 0.0
        return max(0.0, min(1.0, max(values)))

    @staticmethod
    def _excerpt(segments: list[dict[str, Any]], start: float, end: float) -> str:
        texts = [
            str(s.get("text") or "").strip()
            for s in segments
            if float(s.get("end") or 0) >= start and float(s.get("start") or 0) <= end
        ]
        return " ".join(t for t in texts if t).strip()
