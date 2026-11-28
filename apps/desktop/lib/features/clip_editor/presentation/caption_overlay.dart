import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import 'caption_layout.dart';
import 'caption_style_preview.dart';

/// Draggable caption layer drawn ABOVE the video Opacity layer.
/// Soft-wrap + safe bounds mirror backend `caption_layout.py` / ASS export.
class CaptionOverlayLayer extends StatelessWidget {
  const CaptionOverlayLayer({
    super.key,
    required this.text,
    required this.style,
    required this.selected,
    required this.onSelect,
    required this.onStyleChanged,
    this.aspectRatio = '9:16',
  });

  final String text;
  final Map<String, dynamic> style;
  final bool selected;
  final VoidCallback onSelect;
  final ValueChanged<Map<String, dynamic>> onStyleChanged;
  final String aspectRatio;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        if (w <= 0 || h <= 0) return const SizedBox.shrink();

        final layout = CaptionLayout.layout(
          text,
          style,
          aspectRatio: aspectRatio,
        );
        final playResX = layout.playResX;
        final playResY = layout.playResY;
        final scaleX = w / playResX;
        final scaleY = h / playResY;

        final alignment = (style['alignment'] as num?)?.toInt() ?? 2;
        final marginV = (style['margin_v'] as num?)?.toDouble() ?? 80;
        final marginL = (style['margin_l'] as num?)?.toDouble() ?? 40;
        final marginR = (style['margin_r'] as num?)?.toDouble() ?? 40;
        final inset = layout.inset;
        final boxWidth = (layout.boxWidth * scaleX).clamp(40.0, w - 2);

        double left;
        double top;
        if (layout.posX != null && layout.posY != null) {
          left = layout.posX! * scaleX - boxWidth / 2;
          top = layout.posY! * scaleY;
        } else {
          final xFrac = switch (alignment) {
            1 || 4 || 7 => (marginL + inset) / playResX,
            3 || 6 || 9 =>
              1.0 - ((marginR + inset) / playResX) - (boxWidth / w),
            _ => (w - boxWidth) / 2 / w,
          };
          left = xFrac * w;
          final fromBottom = alignment <= 3;
          final fromTop = alignment >= 7;
          final boxHeightScreen = layout.boxHeight * scaleY;
          if (fromTop) {
            top = (marginV + inset) / playResY * h;
          } else if (fromBottom) {
            top = h - ((marginV + inset) / playResY * h) - boxHeightScreen;
          } else {
            top = (h - boxHeightScreen) / 2;
          }
        }

        final safePad = inset * scaleX;
        left = left.clamp(safePad, (w - boxWidth - safePad).clamp(0.0, w));
        top = top.clamp(
          safePad,
          (h - layout.boxHeight * scaleY - safePad).clamp(0.0, h),
        );

        final fontSize =
            ((style['font_size'] as num?)?.toDouble() ?? 48) * scaleY;
        final bold = style['bold'] == true ||
            style['bold'] == 1 ||
            ((style['font_weight'] as num?)?.toInt() ?? 400) >= 600;
        final italic = style['italic'] == true || style['italic'] == 1;
        final primary = CaptionStylePreview.assToColor(
          style['primary_colour']?.toString(),
        ).withOpacity(
          ((style['text_opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0),
        );
        final outlineColor = CaptionStylePreview.assToColor(
          style['outline_colour']?.toString(),
          fallback: Colors.black,
        );
        final back = CaptionStylePreview.assToColor(
          style['back_colour']?.toString(),
          fallback: Colors.black54,
        );
        final bgOpacity =
            ((style['background_opacity'] as num?)?.toDouble() ?? 0)
                .clamp(0.0, 1.0);
        final outline = (style['outline'] as num?)?.toDouble() ?? 0;
        final shadow = (style['shadow'] as num?)?.toDouble() ?? 0;
        final borderStyle = (style['border_style'] as num?)?.toInt() ?? 1;
        final radius = (style['corner_radius'] as num?)?.toDouble() ?? 0;
        final pad = (style['padding'] as num?)?.toDouble() ?? 8;

        final shadows = <Shadow>[];
        if (outline > 0) {
          final o = (outline * scaleY).clamp(1.0, 6.0);
          for (final dx in <double>[-o, 0.0, o]) {
            for (final dy in <double>[-o, 0.0, o]) {
              if (dx == 0 && dy == 0) continue;
              shadows.add(Shadow(offset: Offset(dx, dy), color: outlineColor));
            }
          }
        }
        if (shadow > 0) {
          final s = shadow * scaleY;
          shadows.add(
            Shadow(
              offset: Offset(s, s),
              blurRadius: s,
              color: Colors.black.withOpacity(0.75),
            ),
          );
        }

        Color? boxColor;
        if (borderStyle == 3 || bgOpacity > 0.05) {
          boxColor = back.withOpacity(bgOpacity == 0 ? 0.45 : bgOpacity);
        }

        final wrapped = layout.wrappedText;
        final textAlign = switch (alignment) {
          1 || 4 || 7 => TextAlign.left,
          3 || 6 || 9 => TextAlign.right,
          _ => TextAlign.center,
        };

        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: boxWidth,
              child: GestureDetector(
                onTap: onSelect,
                onPanUpdate: (details) {
                  final centerX = left + boxWidth / 2 + details.delta.dx;
                  final newTop = top + details.delta.dy;
                  var nx = (centerX / w).clamp(0.0, 1.0);
                  var ny = (newTop / h).clamp(0.0, 1.0);
                  final nextStyle = <String, dynamic>{
                    ...style,
                    'pos_x': nx * playResX,
                    'pos_y': ny * playResY,
                    'pos_x_norm': nx,
                    'pos_y_norm': ny,
                  };
                  final clamped = CaptionLayout.layout(
                    text,
                    nextStyle,
                    aspectRatio: aspectRatio,
                  );
                  onStyleChanged({
                    ...nextStyle,
                    if (clamped.posX != null) 'pos_x': clamped.posX,
                    if (clamped.posY != null) 'pos_y': clamped.posY,
                    if (clamped.posX != null)
                      'pos_x_norm': clamped.posX! / playResX,
                    if (clamped.posY != null)
                      'pos_y_norm': clamped.posY! / playResY,
                  });
                },
                child: Container(
                  padding: EdgeInsets.all(pad * scaleY),
                  decoration: BoxDecoration(
                    color: boxColor,
                    borderRadius: BorderRadius.circular(radius),
                    border: selected
                        ? Border.all(color: AppTheme.accent, width: 1.5)
                        : null,
                  ),
                  child: Text(
                    wrapped,
                    textAlign: textAlign,
                    softWrap: true,
                    // No ellipsis — width is constrained; wrap owns overflow.
                    overflow: TextOverflow.visible,
                    style: TextStyle(
                      fontFamily: style['font_name']?.toString(),
                      fontSize: fontSize.clamp(8.0, 200.0),
                      fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
                      letterSpacing:
                          (style['letter_spacing'] as num?)?.toDouble(),
                      height:
                          (style['line_spacing'] as num?)?.toDouble() ?? 1.15,
                      color: primary,
                      shadows: shadows,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
