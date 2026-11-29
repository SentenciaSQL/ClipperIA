"""AI Clip Intelligence API routes."""

from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from app.core.security import require_api_token
from app.infrastructure.database.session import get_db
from app.services.clip_intelligence_service import ClipIntelligenceService

router = APIRouter(
    prefix="/clip-intelligence",
    tags=["clip-intelligence"],
    dependencies=[Depends(require_api_token)],
)


class RuleCreateRequest(BaseModel):
    name: str = Field(min_length=1, max_length=255)
    instruction: str = Field(min_length=1)
    description: str | None = None
    category: str | None = None
    indicators: list[str] = Field(default_factory=list)
    weight: float = 1.0
    min_score: float = 60.0
    min_duration_seconds: float = 8.0
    max_duration_seconds: float = 45.0
    include_terms: list[str] = Field(default_factory=list)
    exclude_terms: list[str] = Field(default_factory=list)
    is_active: bool = True
    config: dict | None = None


class RuleUpdateRequest(BaseModel):
    name: str | None = None
    description: str | None = None
    category: str | None = None
    instruction: str | None = None
    indicators: list[str] | None = None
    weight: float | None = None
    min_score: float | None = None
    min_duration_seconds: float | None = None
    max_duration_seconds: float | None = None
    include_terms: list[str] | None = None
    exclude_terms: list[str] | None = None
    is_active: bool | None = None
    config: dict | None = None


class RuleDuplicateRequest(BaseModel):
    new_name: str | None = None


class AnalyzeRequest(BaseModel):
    media_asset_id: str = Field(min_length=1)
    rule_ids: list[str] | None = None
    config: dict | None = None


class CandidateUpdateRequest(BaseModel):
    title: str | None = None
    categories: list[str] | None = None
    status: str | None = None
    start_seconds: float | None = None
    end_seconds: float | None = None
    explanation: str | None = None


class SendToEditorRequest(BaseModel):
    aspect_ratio: str = "9:16"


class SendManyToEditorRequest(BaseModel):
    candidate_ids: list[str] = Field(default_factory=list)
    aspect_ratio: str = "9:16"


@router.get("/config")
def get_default_config(db: Session = Depends(get_db)) -> dict:
    return ClipIntelligenceService(db).default_config()


@router.get("/rules")
def list_rules(
    kind: str | None = Query(default=None),
    active_only: bool = Query(default=False),
    db: Session = Depends(get_db),
) -> list[dict]:
    return ClipIntelligenceService(db).list_rules(kind=kind, active_only=active_only)


@router.post("/rules", status_code=status.HTTP_201_CREATED)
def create_rule(body: RuleCreateRequest, db: Session = Depends(get_db)) -> dict:
    try:
        return ClipIntelligenceService(db).create_custom_rule(body.model_dump())
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.patch("/rules/{rule_id}")
def update_rule(rule_id: str, body: RuleUpdateRequest, db: Session = Depends(get_db)) -> dict:
    try:
        return ClipIntelligenceService(db).update_rule(
            rule_id, body.model_dump(exclude_unset=True)
        )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.post("/rules/{rule_id}/duplicate", status_code=status.HTTP_201_CREATED)
def duplicate_rule(
    rule_id: str,
    body: RuleDuplicateRequest | None = None,
    db: Session = Depends(get_db),
) -> dict:
    try:
        return ClipIntelligenceService(db).duplicate_rule(
            rule_id, new_name=(body.new_name if body else None)
        )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.delete("/rules/{rule_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_rule(rule_id: str, db: Session = Depends(get_db)) -> None:
    try:
        ClipIntelligenceService(db).delete_rule(rule_id)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/runs")
def list_runs(
    media_asset_id: str | None = Query(default=None),
    db: Session = Depends(get_db),
) -> list[dict]:
    return ClipIntelligenceService(db).list_runs(media_asset_id=media_asset_id)


@router.get("/runs/{run_id}")
def get_run(run_id: str, db: Session = Depends(get_db)) -> dict:
    row = ClipIntelligenceService(db).get_run(run_id)
    if row is None:
        raise HTTPException(status_code=404, detail="Analysis run not found")
    return row


@router.post("/analyze", status_code=status.HTTP_202_ACCEPTED)
def enqueue_analyze(body: AnalyzeRequest, db: Session = Depends(get_db)) -> dict:
    try:
        return ClipIntelligenceService(db).enqueue_analysis(
            body.media_asset_id,
            config=body.config,
            rule_ids=body.rule_ids,
        )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/candidates")
def list_candidates(
    run_id: str | None = Query(default=None),
    media_asset_id: str | None = Query(default=None),
    status: str | None = Query(default=None),
    db: Session = Depends(get_db),
) -> list[dict]:
    return ClipIntelligenceService(db).list_candidates(
        run_id=run_id, media_asset_id=media_asset_id, status=status
    )


@router.patch("/candidates/{candidate_id}")
def update_candidate(
    candidate_id: str,
    body: CandidateUpdateRequest,
    db: Session = Depends(get_db),
) -> dict:
    try:
        return ClipIntelligenceService(db).update_candidate(
            candidate_id, body.model_dump(exclude_unset=True)
        )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.delete("/candidates/{candidate_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_candidate(candidate_id: str, db: Session = Depends(get_db)) -> None:
    try:
        ClipIntelligenceService(db).delete_candidate(candidate_id)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/candidates/{candidate_id}/send-to-editor")
def send_to_editor(
    candidate_id: str,
    body: SendToEditorRequest | None = None,
    db: Session = Depends(get_db),
) -> dict:
    try:
        return ClipIntelligenceService(db).send_to_editor(
            candidate_id,
            aspect_ratio=(body.aspect_ratio if body else "9:16"),
        )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except (ValueError, FileNotFoundError) as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.post("/candidates/send-to-editor")
def send_many_to_editor(body: SendManyToEditorRequest, db: Session = Depends(get_db)) -> dict:
    if not body.candidate_ids:
        raise HTTPException(status_code=400, detail="candidate_ids required")
    try:
        return ClipIntelligenceService(db).send_many_to_editor(
            body.candidate_ids, aspect_ratio=body.aspect_ratio
        )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except (ValueError, FileNotFoundError) as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
