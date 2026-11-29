"""Built-in AI Clip Intelligence rule library.

Categories evolve here without changing the core analysis engine.
"""

from __future__ import annotations

from typing import Any


PRESET_RULES: list[dict[str, Any]] = [
    {
        "slug": "funny_moments",
        "name": "Funny Moments",
        "description": "Jokes, unexpected humor, comic interactions, and spontaneous laughter in context.",
        "category": "Funny Moments",
        "instruction": (
            "Detect jokes, witty comments, humorous situations, funny reactions, comic interactions, "
            "and spontaneous laughter only when the surrounding conversation makes the humor clear. "
            "Do not classify every laugh as funny without conversational context."
        ),
        "indicators": ["joke", "laughter", "banter", "punchline", "sarcasm", "comic timing"],
        "weight": 1.0,
        "min_score": 65.0,
        "min_duration_seconds": 8.0,
        "max_duration_seconds": 40.0,
    },
    {
        "slug": "memorable_quotes",
        "name": "Memorable Quotes",
        "description": "Impactful, quotable lines that still make sense with brief surrounding context.",
        "category": "Memorable Quotes",
        "instruction": (
            "Detect impactful, memorable, inspiring, or sharp statements that remain understandable "
            "with a short surrounding context. Prefer concise quotable phrases over long rambling."
        ),
        "indicators": ["quotable", "punchy statement", "aphorism", "declaration"],
        "weight": 1.05,
        "min_score": 70.0,
        "min_duration_seconds": 6.0,
        "max_duration_seconds": 35.0,
    },
    {
        "slug": "interesting_opinions",
        "name": "Interesting Opinions",
        "description": "Strong arguments, distinctive viewpoints, debates, and conversation-worthy takes.",
        "category": "Interesting Opinions",
        "instruction": (
            "Detect interesting opinions, solid arguments, distinctive viewpoints, debates, comparisons, "
            "and statements likely to spark conversation. Prefer reasoned takes over empty hot takes."
        ),
        "indicators": ["opinion", "argument", "viewpoint", "debate", "comparison"],
        "weight": 1.0,
        "min_score": 65.0,
        "min_duration_seconds": 10.0,
        "max_duration_seconds": 45.0,
    },
    {
        "slug": "surprising_reactions",
        "name": "Surprising Reactions",
        "description": "Surprise, disbelief, spontaneous responses, and sudden conversational turns.",
        "category": "Surprising Reactions",
        "instruction": (
            "Detect surprise, disbelief, spontaneous reactions, unexpected replies, and abrupt shifts "
            "in conversation energy or direction."
        ),
        "indicators": ["surprise", "disbelief", "wow", "unexpected reply", "reaction"],
        "weight": 0.95,
        "min_score": 60.0,
        "min_duration_seconds": 6.0,
        "max_duration_seconds": 30.0,
    },
    {
        "slug": "motivational_moments",
        "name": "Motivational Moments",
        "description": "Advice, inspiration, discipline, growth stories, and encouraging reflections.",
        "category": "Motivational Moments",
        "instruction": (
            "Detect advice, inspiring messages, overcoming adversity stories, reflections on success, "
            "discipline, personal growth, and experiences that can motivate others."
        ),
        "indicators": ["advice", "inspiration", "discipline", "growth", "mindset"],
        "weight": 1.0,
        "min_score": 65.0,
        "min_duration_seconds": 10.0,
        "max_duration_seconds": 45.0,
    },
    {
        "slug": "emotional_moments",
        "name": "Emotional Moments",
        "description": "Vulnerable, moving, confessional, or emotionally intense exchanges.",
        "category": "Emotional Moments",
        "instruction": (
            "Detect moving stories, confessions, vulnerability, emotionally intense conversations, "
            "and genuine emotional reactions. Avoid overstating mild sentiment."
        ),
        "indicators": ["vulnerability", "confession", "emotion", "heartfelt", "moving"],
        "weight": 1.0,
        "min_score": 65.0,
        "min_duration_seconds": 10.0,
        "max_duration_seconds": 50.0,
    },
    {
        "slug": "controversial_statements",
        "name": "Controversial Statements",
        "description": "Challenging, provocative, or disagreement-heavy statements kept in context.",
        "category": "Controversial Statements",
        "instruction": (
            "Detect controversial or provocative statements, disagreements, and claims that challenge "
            "common ideas. Never invent controversy or strip context to make something appear more "
            "provocative than it is."
        ),
        "indicators": ["controversy", "disagreement", "provocative", "challenge", "debate"],
        "weight": 1.0,
        "min_score": 70.0,
        "min_duration_seconds": 10.0,
        "max_duration_seconds": 45.0,
    },
    {
        "slug": "interesting_stories",
        "name": "Interesting Stories",
        "description": "Personal anecdotes and curious stories with a clear beginning, middle, and end.",
        "category": "Interesting Stories",
        "instruction": (
            "Detect personal anecdotes, curious experiences, extraordinary stories, and narratives with "
            "a beginning, development, and ending that keep attention."
        ),
        "indicators": ["anecdote", "story", "narrative arc", "experience"],
        "weight": 1.05,
        "min_score": 65.0,
        "min_duration_seconds": 15.0,
        "max_duration_seconds": 60.0,
    },
    {
        "slug": "educational_moments",
        "name": "Educational Moments",
        "description": "Useful explanations, practical tips, demos, and knowledge-dense passages.",
        "category": "Educational Moments",
        "instruction": (
            "Detect useful explanations, technical concepts, practical tips, demonstrations, and "
            "knowledge that teaches something concrete."
        ),
        "indicators": ["explanation", "how-to", "concept", "demo", "practical tip"],
        "weight": 1.0,
        "min_score": 65.0,
        "min_duration_seconds": 12.0,
        "max_duration_seconds": 55.0,
    },
    {
        "slug": "unexpected_moments",
        "name": "Unexpected Moments",
        "description": "Twists, interesting mistakes, interruptions, and unforeseen turns.",
        "category": "Unexpected Moments",
        "instruction": (
            "Detect unexpected twists, interesting spontaneous mistakes, unforeseen situations, "
            "relevant interruptions, and moments that change the course of the conversation."
        ),
        "indicators": ["twist", "interruption", "glitch", "plot turn", "unexpected"],
        "weight": 0.95,
        "min_score": 60.0,
        "min_duration_seconds": 6.0,
        "max_duration_seconds": 35.0,
    },
]


DEFAULT_ANALYSIS_CONFIG: dict[str, Any] = {
    "min_duration_seconds": 8.0,
    "max_duration_seconds": 45.0,
    "max_candidates": 20,
    "min_score": 60.0,
    "enable_audio_analysis": True,
    "enable_visual_analysis": False,
    "chunk_seconds": 45.0,
    "chunk_overlap_seconds": 10.0,
    "score_bands": {
        "excellent": 90,
        "very_good": 80,
        "interesting": 70,
        "moderate": 60,
    },
}
