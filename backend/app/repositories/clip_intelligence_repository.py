"""Persistence for AI Clip Intelligence rules, runs, and candidates."""

from __future__ import annotations

from typing import Any

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.infrastructure.database.models import (
    ClipIntelligenceCandidate,
    ClipIntelligenceRule,
    ClipIntelligenceRun,
)


class ClipIntelligenceRepository:
    def __init__(self, db: Session) -> None:
        self._db = db

    # --- rules ---
    def get_rule(self, rule_id: str) -> ClipIntelligenceRule | None:
        return self._db.get(ClipIntelligenceRule, rule_id)

    def get_rule_by_slug(self, slug: str) -> ClipIntelligenceRule | None:
        stmt = select(ClipIntelligenceRule).where(ClipIntelligenceRule.slug == slug)
        return self._db.scalars(stmt).first()

    def list_rules(self, *, kind: str | None = None, active_only: bool = False) -> list[ClipIntelligenceRule]:
        stmt = select(ClipIntelligenceRule).order_by(
            ClipIntelligenceRule.kind.asc(),
            ClipIntelligenceRule.name.asc(),
        )
        if kind:
            stmt = stmt.where(ClipIntelligenceRule.kind == kind)
        if active_only:
            stmt = stmt.where(ClipIntelligenceRule.is_active.is_(True))
        return list(self._db.scalars(stmt).all())

    def create_rule(self, **kwargs: Any) -> ClipIntelligenceRule:
        row = ClipIntelligenceRule(**kwargs)
        self._db.add(row)
        self._db.commit()
        self._db.refresh(row)
        return row

    def save_rule(self, row: ClipIntelligenceRule) -> ClipIntelligenceRule:
        self._db.commit()
        self._db.refresh(row)
        return row

    def delete_rule(self, row: ClipIntelligenceRule) -> None:
        self._db.delete(row)
        self._db.commit()

    # --- runs ---
    def get_run(self, run_id: str) -> ClipIntelligenceRun | None:
        return self._db.get(ClipIntelligenceRun, run_id)

    def list_runs(self, *, media_asset_id: str | None = None, limit: int = 50) -> list[ClipIntelligenceRun]:
        stmt = select(ClipIntelligenceRun).order_by(ClipIntelligenceRun.created_at.desc()).limit(limit)
        if media_asset_id:
            stmt = stmt.where(ClipIntelligenceRun.media_asset_id == media_asset_id)
        return list(self._db.scalars(stmt).all())

    def create_run(self, **kwargs: Any) -> ClipIntelligenceRun:
        row = ClipIntelligenceRun(**kwargs)
        self._db.add(row)
        self._db.commit()
        self._db.refresh(row)
        return row

    def save_run(self, row: ClipIntelligenceRun) -> ClipIntelligenceRun:
        self._db.commit()
        self._db.refresh(row)
        return row

    def delete_candidates_for_run(self, run_id: str) -> None:
        rows = self.list_candidates(run_id=run_id)
        for row in rows:
            self._db.delete(row)
        self._db.commit()

    # --- candidates ---
    def get_candidate(self, candidate_id: str) -> ClipIntelligenceCandidate | None:
        return self._db.get(ClipIntelligenceCandidate, candidate_id)

    def list_candidates(
        self,
        *,
        run_id: str | None = None,
        media_asset_id: str | None = None,
        status: str | None = None,
    ) -> list[ClipIntelligenceCandidate]:
        stmt = select(ClipIntelligenceCandidate).order_by(
            ClipIntelligenceCandidate.score.desc(),
            ClipIntelligenceCandidate.start_seconds.asc(),
        )
        if run_id:
            stmt = stmt.where(ClipIntelligenceCandidate.run_id == run_id)
        if media_asset_id:
            stmt = stmt.where(ClipIntelligenceCandidate.media_asset_id == media_asset_id)
        if status:
            stmt = stmt.where(ClipIntelligenceCandidate.status == status)
        return list(self._db.scalars(stmt).all())

    def create_candidate(self, **kwargs: Any) -> ClipIntelligenceCandidate:
        row = ClipIntelligenceCandidate(**kwargs)
        self._db.add(row)
        self._db.commit()
        self._db.refresh(row)
        return row

    def save_candidate(self, row: ClipIntelligenceCandidate) -> ClipIntelligenceCandidate:
        self._db.commit()
        self._db.refresh(row)
        return row

    def delete_candidate(self, row: ClipIntelligenceCandidate) -> None:
        self._db.delete(row)
        self._db.commit()

    @staticmethod
    def serialize_rule(row: ClipIntelligenceRule) -> dict[str, Any]:
        return {
            "id": row.id,
            "slug": row.slug,
            "name": row.name,
            "description": row.description,
            "category": row.category,
            "kind": row.kind,
            "instruction": row.instruction,
            "indicators": row.indicators_json or [],
            "weight": row.weight,
            "min_score": row.min_score,
            "min_duration_seconds": row.min_duration_seconds,
            "max_duration_seconds": row.max_duration_seconds,
            "include_terms": row.include_terms_json or [],
            "exclude_terms": row.exclude_terms_json or [],
            "is_active": row.is_active,
            "is_system": row.is_system,
            "config": row.config_json or {},
            "created_at": row.created_at.isoformat() if row.created_at else None,
            "updated_at": row.updated_at.isoformat() if row.updated_at else None,
        }

    @staticmethod
    def serialize_run(row: ClipIntelligenceRun) -> dict[str, Any]:
        return {
            "id": row.id,
            "media_asset_id": row.media_asset_id,
            "project_id": row.project_id,
            "status": row.status,
            "stage": row.stage,
            "progress": row.progress,
            "config": row.config_json or {},
            "rule_ids": row.rule_ids_json or [],
            "summary": row.summary_json or {},
            "error_message": row.error_message,
            "job_id": row.job_id,
            "created_at": row.created_at.isoformat() if row.created_at else None,
            "updated_at": row.updated_at.isoformat() if row.updated_at else None,
        }

    @staticmethod
    def serialize_candidate(row: ClipIntelligenceCandidate) -> dict[str, Any]:
        duration = max(0.0, float(row.end_seconds) - float(row.start_seconds))
        return {
            "id": row.id,
            "run_id": row.run_id,
            "media_asset_id": row.media_asset_id,
            "title": row.title,
            "categories": row.categories_json or [],
            "rule_ids": row.rule_ids_json or [],
            "score": row.score,
            "start_seconds": row.start_seconds,
            "end_seconds": row.end_seconds,
            "duration_seconds": round(duration, 3),
            "transcript_excerpt": row.transcript_excerpt,
            "explanation": row.explanation,
            "evidence": row.evidence_json or {},
            "score_breakdown": row.score_breakdown_json or {},
            "status": row.status,
            "clip_id": row.clip_id,
            "created_at": row.created_at.isoformat() if row.created_at else None,
            "updated_at": row.updated_at.isoformat() if row.updated_at else None,
        }
