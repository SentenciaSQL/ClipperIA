import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/theme/app_theme.dart';

/// Extra audio layered on top of the clip's baked video audio (music / VO).
class PreviewSideAudio {
  const PreviewSideAudio({
    required this.filePath,
    this.volume = 1.0,
    this.offset = Duration.zero,
  });

  final String filePath;
  final double volume;
  final Duration offset;
}

/// Embedded video preview for a local file path (Windows/desktop via fvp).
///
/// Respects [volume] for the clip's baked audio and plays [sideAudio] in sync
/// so Audio-tab mute/volume/music changes are audible before Render.
class LocalVideoPreview extends StatefulWidget {
  const LocalVideoPreview({
    super.key,
    required this.filePath,
    this.networkUrl,
    this.onPlaybackTick,
    this.seekTo,
    this.volume = 1.0,
    this.sideAudio = const [],
  });

  final String? filePath;
  final String? networkUrl;
  final void Function(Duration position, bool isPlaying)? onPlaybackTick;
  final Duration? seekTo;

  /// Gain for the clip file's embedded audio (original track × master).
  final double volume;

  /// Imported music / voice-over files mixed into the preview.
  final List<PreviewSideAudio> sideAudio;

  @override
  State<LocalVideoPreview> createState() => _LocalVideoPreviewState();
}

class _LocalVideoPreviewState extends State<LocalVideoPreview> {
  VideoPlayerController? _controller;
  final List<VideoPlayerController> _sideControllers = [];
  final List<PreviewSideAudio> _sideMeta = [];
  String? _error;
  bool _loading = true;
  Duration? _lastSeek;
  String _sideKey = '';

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
    if (oldWidget.volume != widget.volume) {
      _applyMainVolume();
    }
    final nextKey = _sideSignature(widget.sideAudio);
    if (nextKey != _sideKey) {
      _reloadSideAudio();
    } else {
      _applySideVolumes();
    }
    _maybeSeek();
  }

  String _sideSignature(List<PreviewSideAudio> tracks) {
    // Volume changes apply in place — do not rebuild controllers for gain tweaks.
    return tracks
        .map((t) => '${t.filePath}|${t.offset.inMilliseconds}')
        .join(';');
  }

  Future<void> _init() async {
    await _disposeAll();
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
      await controller.setVolume(widget.volume.clamp(0.0, 1.0));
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
      await _reloadSideAudio();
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

  Future<void> _reloadSideAudio() async {
    for (final c in _sideControllers) {
      await c.dispose();
    }
    _sideControllers.clear();
    _sideMeta.clear();
    _sideKey = _sideSignature(widget.sideAudio);

    for (final track in widget.sideAudio) {
      if (track.filePath.isEmpty || !File(track.filePath).existsSync()) {
        continue;
      }
      try {
        final c = VideoPlayerController.file(File(track.filePath));
        await c.initialize();
        await c.setLooping(true);
        await c.setVolume(track.volume.clamp(0.0, 1.0));
        _sideControllers.add(c);
        _sideMeta.add(track);
      } catch (_) {
        // Skip unreadable side files (preview still works for video).
      }
    }
    final main = _controller;
    if (main != null && main.value.isInitialized) {
      await _syncSideTo(main.value.position, playing: main.value.isPlaying);
    }
    if (mounted) setState(() {});
  }

  Future<void> _applyMainVolume() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    await c.setVolume(widget.volume.clamp(0.0, 1.0));
  }

  Future<void> _applySideVolumes() async {
    for (var i = 0; i < _sideControllers.length; i++) {
      final vol = i < widget.sideAudio.length
          ? widget.sideAudio[i].volume
          : _sideMeta[i].volume;
      await _sideControllers[i].setVolume(vol.clamp(0.0, 1.0));
    }
  }

  Future<void> _syncSideTo(Duration position, {required bool playing}) async {
    for (var i = 0; i < _sideControllers.length; i++) {
      final meta = _sideMeta[i];
      final c = _sideControllers[i];
      final local = position - meta.offset;
      if (local.isNegative) {
        if (c.value.isPlaying) await c.pause();
        continue;
      }
      final drift =
          (c.value.position.inMilliseconds - local.inMilliseconds).abs();
      if (drift > 120) {
        await c.seekTo(local);
      }
      if (playing && !c.value.isPlaying) {
        await c.play();
      } else if (!playing && c.value.isPlaying) {
        await c.pause();
      }
    }
  }

  void _onTick() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    widget.onPlaybackTick?.call(c.value.position, c.value.isPlaying);
    // Fire-and-forget sync; ignore errors from disposed controllers.
    _syncSideTo(c.value.position, playing: c.value.isPlaying);
  }

  void _maybeSeek() {
    final target = widget.seekTo;
    final c = _controller;
    if (target == null || c == null || !c.value.isInitialized) return;
    if (_lastSeek == target) return;
    _lastSeek = target;
    c.seekTo(target).then((_) {
      _syncSideTo(target, playing: c.value.isPlaying);
    });
  }

  Future<void> _togglePlay() async {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
      await _syncSideTo(c.value.position, playing: false);
    } else {
      await c.play();
      await _syncSideTo(c.value.position, playing: true);
    }
    if (mounted) setState(() {});
  }

  Future<void> _disposeAll() async {
    _controller?.removeListener(_onTick);
    await _controller?.dispose();
    _controller = null;
    for (final c in _sideControllers) {
      await c.dispose();
    }
    _sideControllers.clear();
    _sideMeta.clear();
    _sideKey = '';
    _lastSeek = null;
  }

  @override
  void dispose() {
    _disposeAll();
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
                  onPressed: _togglePlay,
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
