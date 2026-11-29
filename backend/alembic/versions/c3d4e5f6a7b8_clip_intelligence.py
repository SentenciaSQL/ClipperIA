"""AI Clip Intelligence tables

Revision ID: c3d4e5f6a7b8
Revises: a1b2c3d4e5f6
Create Date: 2026-11-29 14:30:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = "c3d4e5f6a7b8"
down_revision: Union[str, None] = "a1b2c3d4e5f6"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        "clip_intelligence_rules",
        sa.Column("id", sa.String(length=36), nullable=False),
        sa.Column("slug", sa.String(length=128), nullable=False),
        sa.Column("name", sa.String(length=255), nullable=False),
        sa.Column("description", sa.Text(), nullable=True),
        sa.Column("category", sa.String(length=128), nullable=False),
        sa.Column("kind", sa.String(length=32), nullable=False),
        sa.Column("instruction", sa.Text(), nullable=False),
        sa.Column("indicators_json", sa.JSON(), nullable=True),
        sa.Column("weight", sa.Float(), nullable=False),
        sa.Column("min_score", sa.Float(), nullable=False),
        sa.Column("min_duration_seconds", sa.Float(), nullable=False),
        sa.Column("max_duration_seconds", sa.Float(), nullable=False),
        sa.Column("include_terms_json", sa.JSON(), nullable=True),
        sa.Column("exclude_terms_json", sa.JSON(), nullable=True),
        sa.Column("is_active", sa.Boolean(), nullable=False),
        sa.Column("is_system", sa.Boolean(), nullable=False),
        sa.Column("config_json", sa.JSON(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.text("(CURRENT_TIMESTAMP)"), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.text("(CURRENT_TIMESTAMP)"), nullable=False),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("slug", name="uq_clip_intelligence_rules_slug"),
    )
    op.create_index(
        "ix_clip_intelligence_rules_kind_active",
        "clip_intelligence_rules",
        ["kind", "is_active"],
        unique=False,
    )

    op.create_table(
        "clip_intelligence_runs",
        sa.Column("id", sa.String(length=36), nullable=False),
        sa.Column("media_asset_id", sa.String(length=36), nullable=False),
        sa.Column("project_id", sa.String(length=36), nullable=True),
        sa.Column("status", sa.String(length=64), nullable=False),
        sa.Column("stage", sa.String(length=128), nullable=True),
        sa.Column("progress", sa.Float(), nullable=False),
        sa.Column("config_json", sa.JSON(), nullable=True),
        sa.Column("rule_ids_json", sa.JSON(), nullable=True),
        sa.Column("summary_json", sa.JSON(), nullable=True),
        sa.Column("error_message", sa.Text(), nullable=True),
        sa.Column("job_id", sa.String(length=36), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.text("(CURRENT_TIMESTAMP)"), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.text("(CURRENT_TIMESTAMP)"), nullable=False),
        sa.ForeignKeyConstraint(["media_asset_id"], ["media_assets.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["project_id"], ["projects.id"], ondelete="SET NULL"),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index(
        "ix_clip_intelligence_runs_media_created",
        "clip_intelligence_runs",
        ["media_asset_id", "created_at"],
        unique=False,
    )
    op.create_index(
        op.f("ix_clip_intelligence_runs_media_asset_id"),
        "clip_intelligence_runs",
        ["media_asset_id"],
        unique=False,
    )

    op.create_table(
        "clip_intelligence_candidates",
        sa.Column("id", sa.String(length=36), nullable=False),
        sa.Column("run_id", sa.String(length=36), nullable=False),
        sa.Column("media_asset_id", sa.String(length=36), nullable=False),
        sa.Column("title", sa.String(length=255), nullable=False),
        sa.Column("categories_json", sa.JSON(), nullable=True),
        sa.Column("rule_ids_json", sa.JSON(), nullable=True),
        sa.Column("score", sa.Float(), nullable=False),
        sa.Column("start_seconds", sa.Float(), nullable=False),
        sa.Column("end_seconds", sa.Float(), nullable=False),
        sa.Column("transcript_excerpt", sa.Text(), nullable=True),
        sa.Column("explanation", sa.Text(), nullable=True),
        sa.Column("evidence_json", sa.JSON(), nullable=True),
        sa.Column("score_breakdown_json", sa.JSON(), nullable=True),
        sa.Column("status", sa.String(length=64), nullable=False),
        sa.Column("clip_id", sa.String(length=36), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.text("(CURRENT_TIMESTAMP)"), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.text("(CURRENT_TIMESTAMP)"), nullable=False),
        sa.ForeignKeyConstraint(["clip_id"], ["clips.id"], ondelete="SET NULL"),
        sa.ForeignKeyConstraint(["media_asset_id"], ["media_assets.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["run_id"], ["clip_intelligence_runs.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index(
        "ix_clip_intelligence_candidates_run_score",
        "clip_intelligence_candidates",
        ["run_id", "score"],
        unique=False,
    )
    op.create_index(
        op.f("ix_clip_intelligence_candidates_run_id"),
        "clip_intelligence_candidates",
        ["run_id"],
        unique=False,
    )
    op.create_index(
        op.f("ix_clip_intelligence_candidates_media_asset_id"),
        "clip_intelligence_candidates",
        ["media_asset_id"],
        unique=False,
    )


def downgrade() -> None:
    op.drop_index(op.f("ix_clip_intelligence_candidates_media_asset_id"), table_name="clip_intelligence_candidates")
    op.drop_index(op.f("ix_clip_intelligence_candidates_run_id"), table_name="clip_intelligence_candidates")
    op.drop_index("ix_clip_intelligence_candidates_run_score", table_name="clip_intelligence_candidates")
    op.drop_table("clip_intelligence_candidates")
    op.drop_index(op.f("ix_clip_intelligence_runs_media_asset_id"), table_name="clip_intelligence_runs")
    op.drop_index("ix_clip_intelligence_runs_media_created", table_name="clip_intelligence_runs")
    op.drop_table("clip_intelligence_runs")
    op.drop_index("ix_clip_intelligence_rules_kind_active", table_name="clip_intelligence_rules")
    op.drop_table("clip_intelligence_rules")
