import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/theme/app_theme.dart';

/// Embedded video preview for a local file path (Windows/desktop via fvp).
///
/// Reports playback position so parents (e.g. Clip Editor) can sync caption overlays.
class LocalVideoPreview extends StatefulWidget {
  const LocalVideoPreview({
    super.key,
    required this.filePath,
    this.networkUrl,
    this.onPlaybackTick,
    this.seekTo,
  });

  final String? filePath;
  final String? networkUrl;

  /// Called when position or playing state changes (throttled by the player).
  final void Function(Duration position, bool isPlaying)? onPlaybackTick;

  /// When this duration changes, the player seeks to it (e.g. cue selection).
  final Duration? seekTo;

  @override
  State<LocalVideoPreview> createState() => _LocalVideoPreviewState();
}

class _LocalVideoPreviewState extends State<LocalVideoPreview> {
  VideoPlayerController? _controller;
  String? _error;
  bool _loading = true;
  Duration? _lastSeek;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void didUpdateWidget(covariant LocalVideoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath ||
        oldWidget.networkUrl != widget.networkUrl) {
      _init();
      return;
    }
    _maybeSeek();
  }

  Future<void> _init() async {
    final old = _controller;
    if (old != null) {
      old.removeListener(_onTick);
      await old.dispose();
    }
    _controller = null;
    _lastSeek = null;
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    final path = widget.filePath;
    try {
      late final VideoPlayerController controller;
      if (path != null && path.isNotEmpty && File(path).existsSync()) {
        controller = VideoPlayerController.file(File(path));
      } else if (widget.networkUrl != null && widget.networkUrl!.isNotEmpty) {
        controller = VideoPlayerController.networkUrl(
          Uri.parse(widget.networkUrl!),
        );
      } else {
        setState(() {
          _loading = false;
          _error = 'No local clip file available yet.';
        });
        return;
      }
      await controller.initialize();
      await controller.setLooping(true);
      controller.addListener(_onTick);
      if (!mounted) {
        controller.removeListener(_onTick);
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _loading = false;
      });
      _maybeSeek();
      _onTick();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Preview failed: $error';
      });
    }
  }

  void _onTick() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    widget.onPlaybackTick?.call(c.value.position, c.value.isPlaying);
  }

  void _maybeSeek() {
    final target = widget.seekTo;
    final c = _controller;
    if (target == null || c == null || !c.value.isInitialized) return;
    if (_lastSeek == target) return;
    _lastSeek = target;
    c.seekTo(target);
  }

  @override
  void dispose() {
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null ||
        _controller == null ||
        !_controller!.value.isInitialized) {
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _error ?? 'Preview unavailable',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
          ),
        ),
      );
    }

    final controller = _controller!;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AspectRatio(
            aspectRatio: controller.value.aspectRatio == 0
                ? 16 / 9
                : controller.value.aspectRatio,
            child: VideoPlayer(controller),
          ),
          Positioned(
            bottom: 12,
            left: 12,
            right: 12,
            child: Row(
              children: [
                IconButton(
                  color: Colors.white,
                  onPressed: () {
                    setState(() {
                      if (controller.value.isPlaying) {
                        controller.pause();
                      } else {
                        controller.play();
                      }
                    });
                  },
                  icon: Icon(
                    controller.value.isPlaying ? Icons.pause : Icons.play_arrow,
                  ),
                ),
                Expanded(
                  child: VideoProgressIndicator(
                    controller,
                    allowScrubbing: true,
                    colors: const VideoProgressColors(
                      playedColor: AppTheme.accent,
                      bufferedColor: AppTheme.accentMuted,
                      backgroundColor: AppTheme.border,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
