# Caption horizontal wrap + safe bounds

## Problem

Large font sizes caused captions to spill past the left/right edges of 9:16, 16:9, and 1:1 canvases. Preview used `TextOverflow.ellipsis` while ASS used a fixed 1080×1920 PlayRes, so preview and export disagreed.

## Solution

Shared layout rules in:

- Backend: `app/services/caption_layout.py`
- Flutter: `caption_layout.dart` (same char-width factors)

### Rules
1. **PlayRes follows aspect** — 9:16 → 1080×1920, 16:9 → 1920×1080, 1:1 → 1080×1080.
2. **Soft-wrap by words** into `\N` lines before ASS burn-in (`\q2` disables libass re-wrap). Font size is never auto-reduced.
3. **Overlong words** are split into character chunks that fit `max_width`.
4. **`max_width_norm`** (fraction of canvas, default 0.92) drives the wrap box; legacy `max_width` still accepted.
5. **Safe inset** = outline + shadow + padding; drag/`\pos` clamped inside the canvas.
6. Preview `CaptionOverlayLayer` uses the same wrap + clamp; video opacity remains a sibling layer.

## Manual validation

```powershell
git pull
.\start-backend.cmd
cd apps\desktop
flutter run -d windows
```

For each aspect **9:16 / 16:9 / 1:1**:
1. Generate captions → raise font size to ~90–120.
2. Confirm multi-line wrap, no horizontal spill.
3. Drag near edges → position snaps inside margins.
4. Change max width % → reflow.
5. Render/export → match preview.
