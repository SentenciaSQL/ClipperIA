/// Shared caption layout rules mirrored from backend `caption_layout.py`.
/// Keep factors in sync so Flutter preview wrapping matches ASS export.
class CaptionLayout {
  CaptionLayout._();

  static const double charWidthFactor = 0.56;
  static const double charWidthFactorBold = 0.62;
  static const double safeWidthFactor = 0.98;

  static List<double> playResForAspect(String? aspectRatio) {
    final a = (aspectRatio ?? '9:16').trim().toLowerCase().replaceAll(' ', '');
    if (a == '16:9' || a == '16x9') return <double>[1920, 1080];
    if (a == '1:1' || a == '1x1') return <double>[1080, 1080];
    if (a == '4:5' || a == '4x5') return <double>[1080, 1350];
    return <double>[1080, 1920];
  }

  static double estimateCharWidth(
    double fontSize, {
    bool bold = false,
    double letterSpacing = 0,
  }) {
    final factor = bold ? charWidthFactorBold : charWidthFactor;
    final w = fontSize * factor + letterSpacing;
    return w < 1 ? 1 : w;
  }

  static double measureTextWidth(
    String text,
    double fontSize, {
    bool bold = false,
    double letterSpacing = 0,
  }) {
    if (text.isEmpty) return 0;
    final cw = estimateCharWidth(
      fontSize,
      bold: bold,
      letterSpacing: letterSpacing,
    );
    var width = 0.0;
    for (final unit in text.runes) {
      final ch = String.fromCharCode(unit);
      width += ch == ' ' ? cw * 0.35 : cw;
    }
    return width;
  }

  static List<String> softWrapLines(
    String text,
    double maxWidth,
    double fontSize, {
    bool bold = false,
    double letterSpacing = 0,
    int? maxLines,
  }) {
    final cleaned = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    if (cleaned.isEmpty) return <String>[''];

    const hardCap = 24;
    final preferred = (maxLines != null && maxLines > 0) ? maxLines : hardCap;
    final lineLimit = preferred > hardCap ? preferred : hardCap;
    final usableRaw = maxWidth * safeWidthFactor;
    final usable = usableRaw < 8 ? 8.0 : usableRaw;

    final lines = <String>[];
    for (final para in cleaned.split('\n')) {
      final words = para.split(' ').where((w) => w.isNotEmpty).toList();
      if (words.isEmpty) {
        words.add('');
      }
      var current = '';
      for (final word in words) {
        final chunks = _splitOverlongWord(
          word,
          usable,
          fontSize,
          bold: bold,
          letterSpacing: letterSpacing,
        );
        for (final chunk in chunks) {
          final candidate = current.isEmpty ? chunk : '$current $chunk';
          if (measureTextWidth(
                candidate,
                fontSize,
                bold: bold,
                letterSpacing: letterSpacing,
              ) <=
              usable) {
            current = candidate;
          } else {
            if (current.isNotEmpty) {
              lines.add(current);
            }
            current = chunk;
          }
        }
      }
      if (current.isNotEmpty || lines.isEmpty) {
        lines.add(current);
      }
    }

    if (lines.length > lineLimit) {
      final head = lines.sublist(0, lineLimit - 1);
      final tail = lines.sublist(lineLimit - 1).join(' ');
      return <String>[...head, tail];
    }
    return lines.isEmpty ? <String>[''] : lines;
  }

  static List<String> _splitOverlongWord(
    String word,
    double maxWidth,
    double fontSize, {
    required bool bold,
    required double letterSpacing,
  }) {
    if (measureTextWidth(
          word,
          fontSize,
          bold: bold,
          letterSpacing: letterSpacing,
        ) <=
        maxWidth) {
      return <String>[word];
    }
    final chunks = <String>[];
    var buf = '';
    for (final unit in word.runes) {
      final ch = String.fromCharCode(unit);
      final trial = '$buf$ch';
      if (measureTextWidth(
            trial,
            fontSize,
            bold: bold,
            letterSpacing: letterSpacing,
          ) <=
          maxWidth) {
        buf = trial;
      } else {
        if (buf.isNotEmpty) {
          chunks.add(buf);
        }
        buf = ch;
      }
    }
    if (buf.isNotEmpty) {
      chunks.add(buf);
    }
    return chunks.isEmpty ? <String>[word] : chunks;
  }

  static double effectInset(Map<String, dynamic> style) {
    final outline = (style['outline'] as num?)?.toDouble() ?? 0;
    final shadow = (style['shadow'] as num?)?.toDouble() ?? 0;
    final padding = (style['padding'] as num?)?.toDouble() ?? 0;
    return outline + shadow + padding;
  }

  static double resolveBoxWidth(Map<String, dynamic> style, double playResX) {
    final inset = effectInset(style);
    final marginL = (style['margin_l'] as num?)?.toDouble() ?? 40;
    final marginR = (style['margin_r'] as num?)?.toDouble() ?? 40;
    final usable = playResX - marginL - marginR - 2 * inset;
    final usableClamped = usable < 32 ? 32.0 : usable;
    var maxWidth = (style['max_width'] as num?)?.toDouble() ?? playResX;
    final norm = style['max_width_norm'];
    if (norm is num) {
      maxWidth = norm.toDouble() * playResX;
    }
    final w = maxWidth < usableClamped ? maxWidth : usableClamped;
    return w < 32 ? 32.0 : w;
  }

  static List<double?> clampPosition({
    required double? posX,
    required double? posY,
    required double boxWidth,
    required double boxHeight,
    required double playResX,
    required double playResY,
    required double inset,
  }) {
    if (posX == null || posY == null) {
      return <double?>[posX, posY];
    }
    final half = boxWidth / 2;
    final minX = inset + half;
    final maxX = playResX - inset - half;
    final minY = inset;
    var maxY = playResY - inset - boxHeight;
    if (maxY < minY) {
      maxY = minY;
    }
    final cx = maxX < minX ? playResX / 2 : posX.clamp(minX, maxX).toDouble();
    final cy = posY.clamp(minY, maxY).toDouble();
    return <double?>[cx, cy];
  }

  static CaptionLayoutResult layout(
    String text,
    Map<String, dynamic> style, {
    String? aspectRatio,
  }) {
    final play = playResForAspect(aspectRatio);
    final playX = play[0];
    final playY = play[1];
    final bold = style['bold'] == true ||
        style['bold'] == 1 ||
        ((style['font_weight'] as num?)?.toInt() ?? 400) >= 600;
    final fontSize = (style['font_size'] as num?)?.toDouble() ?? 48;
    final letterSpacing = (style['letter_spacing'] as num?)?.toDouble() ?? 0;
    final boxW = resolveBoxWidth(style, playX);
    final lines = softWrapLines(
      text,
      boxW,
      fontSize,
      bold: bold,
      letterSpacing: letterSpacing,
      maxLines: (style['max_lines'] as num?)?.toInt() ?? 8,
    );
    final lineSpacing = (style['line_spacing'] as num?)?.toDouble() ?? 1.15;
    final padding = (style['padding'] as num?)?.toDouble() ?? 0;
    final rawH = lines.length * fontSize * lineSpacing;
    final boxH = (rawH < fontSize ? fontSize : rawH) + 2 * padding;
    final inset = effectInset(style);
    final clamped = clampPosition(
      posX: (style['pos_x'] as num?)?.toDouble(),
      posY: (style['pos_y'] as num?)?.toDouble(),
      boxWidth: boxW,
      boxHeight: boxH,
      playResX: playX,
      playResY: playY,
      inset: inset,
    );
    return CaptionLayoutResult(
      playResX: playX,
      playResY: playY,
      boxWidth: boxW,
      boxHeight: boxH,
      lines: lines,
      wrappedText: lines.join('\n'),
      posX: clamped[0],
      posY: clamped[1],
      inset: inset,
    );
  }
}

class CaptionLayoutResult {
  const CaptionLayoutResult({
    required this.playResX,
    required this.playResY,
    required this.boxWidth,
    required this.boxHeight,
    required this.lines,
    required this.wrappedText,
    required this.posX,
    required this.posY,
    required this.inset,
  });

  final double playResX;
  final double playResY;
  final double boxWidth;
  final double boxHeight;
  final List<String> lines;
  final String wrappedText;
  final double? posX;
  final double? posY;
  final double inset;
}
