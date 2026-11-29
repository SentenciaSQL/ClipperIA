import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/media_asset.dart';
import '../../../core/services/backend_connection.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/section_header.dart';
import '../../video_library/presentation/video_library_providers.dart';

final highlightsProvider =
    FutureProvider.family<List<Map<String, dynamic>>, String?>((ref, mediaId) async {
  final status = ref.watch(backendConnectionProvider);
  if (status.state != BackendConnectionState.connected) return [];
  return ref.watch(apiClientProvider).listHighlights(mediaId: mediaId);
});

final jobsProvider = FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final status = ref.watch(backendConnectionProvider);
  if (status.state != BackendConnectionState.connected) return [];
  return ref.watch(apiClientProvider).listJobs();
});

class HighlightsPage extends ConsumerStatefulWidget {
  const HighlightsPage({super.key});

  @override
  ConsumerState<HighlightsPage> createState() => _HighlightsPageState();
}

class _HighlightsPageState extends ConsumerState<HighlightsPage> {
  String? _message;
  bool _busy = false;
  String? _updatingId;
  String? _selectedMediaId;
  final Set<String> _selectedHighlightIds = <String>{};

  void _syncSelectedMedia(List<MediaAsset> items) {
    if (items.isEmpty) {
      _selectedMediaId = null;
      return;
    }
    final exists = items.any((m) => m.id == _selectedMediaId);
    if (!exists) _selectedMediaId = items.first.id;
  }

  void _refreshHighlights() {
    ref.invalidate(highlightsProvider(_selectedMediaId));
    ref.invalidate(jobsProvider);
  }

  Future<void> _runPipeline(String mediaId) async {
    setState(() {
      _busy = true;
      _message = 'Queueing transcription → analysis → highlights…';
    });
    final api = ref.read(apiClientProvider);
    try {
      final tJob = await api.enqueueTranscription(mediaId);
      setState(() => _message = 'Transcription queued. Waiting for completion…');
      await _waitForJob(tJob, fallbackType: 'transcribe_media');
      final sJob = await api.enqueueSemanticAnalysis(mediaId);
      setState(() => _message = 'Semantic analysis queued…');
      await _waitForJob(sJob, fallbackType: 'semantic_analysis');
      final hJob = await api.enqueueHighlightDetection(mediaId);
      setState(() => _message = 'Highlight detection queued…');
      await _waitForJob(hJob, fallbackType: 'detect_highlights');
      setState(() => _message = 'Pipeline completed.');
      _refreshHighlights();
    } catch (error) {
      setState(() => _message = 'Pipeline failed: $error');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _waitForJob(
    Map<String, dynamic> job, {
    required String fallbackType,
  }) async {
    final api = ref.read(apiClientProvider);
    final jobId = job['id']?.toString();
    // Long media + visual sampling can exceed several minutes.
    for (var i = 0; i < 900; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      final jobs = await api.listJobs(limit: 40);
      Map<String, dynamic>? match;
      if (jobId != null) {
        for (final j in jobs) {
          if (j['id']?.toString() == jobId) {
            match = j;
            break;
          }
        }
      }
      if (match == null) {
        for (final j in jobs) {
          if (j['job_type'] == fallbackType) {
            match = j;
            break;
          }
        }
      }
      if (match == null) continue;
      final status = match['status']?.toString();
      final progress = (match['progress'] as num?)?.toStringAsFixed(0) ?? '0';
      final stage = match['current_stage']?.toString() ?? '';
      if (mounted) {
        setState(() {
          _message = '$fallbackType · $status · $progress% · $stage';
        });
      }
      if (status == 'completed') return;
      if (status == 'failed') {
        throw StateError(match['error_message']?.toString() ?? 'Job failed');
      }
    }
    throw StateError(
      'Timed out waiting for $fallbackType. The backend job may still be running; tap Refresh later.',
    );
  }

  Future<void> _setStatus(Map<String, dynamic> item, String status) async {
    final id = item['id'] as String;
    setState(() {
      _updatingId = id;
      _message = status == 'accepted'
          ? 'Marking highlight as accepted…'
          : 'Marking highlight as rejected…';
    });
    try {
      await ref.read(apiClientProvider).updateHighlightStatus(id, status);
      _refreshHighlights();
      if (!mounted) return;
      setState(() {
        _message = status == 'accepted'
            ? 'Highlight accepted. It will be preferred when generating clips.'
            : 'Highlight rejected.';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            status == 'accepted' ? 'Highlight accepted' : 'Highlight rejected',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (error) {
      setState(() => _message = 'Status update failed: $error');
    } finally {
      if (mounted) setState(() => _updatingId = null);
    }
  }

  Future<void> _deleteHighlight(Map<String, dynamic> item) async {
    final start = (item['start_seconds'] as num?)?.toStringAsFixed(1) ?? '?';
    final end = (item['end_seconds'] as num?)?.toStringAsFixed(1) ?? '?';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Delete highlight'),
        content: Text('Delete highlight $start→${end}s from the list?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _updatingId = item['id'] as String;
      _message = 'Deleting highlight…';
    });
    try {
      final id = item['id'] as String;
      await ref.read(apiClientProvider).deleteHighlight(id);
      _selectedHighlightIds.remove(id);
      _refreshHighlights();
      if (!mounted) return;
      setState(() => _message = 'Highlight deleted.');
    } catch (error) {
      setState(() => _message = 'Delete failed: $error');
    } finally {
      if (mounted) setState(() => _updatingId = null);
    }
  }

  Future<void> _clearHighlightsForMedia(String mediaId, String label) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Clear highlights'),
        content: Text('Delete all AI highlights for "$label"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _message = 'Clearing highlights…';
    });
    try {
      final result =
          await ref.read(apiClientProvider).clearHighlightsForMedia(mediaId);
      _selectedHighlightIds.clear();
      _refreshHighlights();
      if (!mounted) return;
      setState(() => _message = 'Cleared ${result['deleted'] ?? 0} highlight(s).');
    } catch (error) {
      setState(() => _message = 'Clear failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteSelectedHighlights() async {
    if (_selectedHighlightIds.isEmpty) return;
    final count = _selectedHighlightIds.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Delete selected highlights'),
        content: Text('Delete $count selected highlight(s)?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete selected'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _message = 'Deleting selected highlights…';
    });
    try {
      final result = await ref
          .read(apiClientProvider)
          .deleteHighlightsBulk(_selectedHighlightIds.toList(growable: false));
      _selectedHighlightIds.clear();
      _refreshHighlights();
      if (!mounted) return;
      setState(() => _message = 'Deleted ${result['deleted'] ?? 0} highlight(s).');
    } catch (error) {
      setState(() => _message = 'Bulk delete failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'accepted':
        return AppTheme.accent;
      case 'rejected':
        return AppTheme.danger;
      default:
        return AppTheme.warning;
    }
  }

  @override
  Widget build(BuildContext context) {
    final backend = ref.watch(backendConnectionProvider);
    final highlights = ref.watch(highlightsProvider(_selectedMediaId));
    final media = ref.watch(mediaListProvider);
    final jobs = ref.watch(jobsProvider);

    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(
            title: 'AI Highlights',
            subtitle:
                'Ranked moments from audio, speech, semantics, and visual change signals.',
          ),
          const SizedBox(height: 16),
          if (backend.state != BackendConnectionState.connected)
            const Text('Connect to the backend to review highlights.')
          else ...[
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                media.when(
                  data: (items) {
                    if (items.isEmpty) {
                      return const Text('Import a video in Video Library first.');
                    }
                    _syncSelectedMedia(items);
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Video:'),
                        const SizedBox(width: 8),
                        DropdownButton<String>(
                          value: _selectedMediaId,
                          items: [
                            for (final item in items)
                              DropdownMenuItem(
                                value: item.id,
                                child: SizedBox(
                                  width: 320,
                                  child: Text(
                                    item.originalFilename,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                          ],
                          onChanged: _busy
                              ? null
                              : (id) {
                                  if (id == null) return;
                                  setState(() {
                                    _selectedMediaId = id;
                                    _selectedHighlightIds.clear();
                                  });
                                  _refreshHighlights();
                                },
                        ),
                      ],
                    );
                  },
                  loading: () => const CircularProgressIndicator(),
                  error: (e, _) => Text('$e'),
                ),
                media.when(
                  data: (items) {
                    if (items.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    _syncSelectedMedia(items);
                    final selected = items.firstWhere(
                      (m) => m.id == _selectedMediaId,
                      orElse: () => items.first,
                    );
                    return FilledButton.icon(
                      onPressed: _busy ? null : () => _runPipeline(selected.id),
                      icon: const Icon(Icons.auto_awesome),
                      label: Text(
                        _busy
                            ? 'Processing…'
                            : 'Analyze selected video (${selected.originalFilename})',
                      ),
                    );
                  },
                  loading: () => const CircularProgressIndicator(),
                  error: (e, _) => Text('$e'),
                ),
                OutlinedButton.icon(
                  onPressed: _refreshHighlights,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
                media.when(
                  data: (items) {
                    if (items.isEmpty) return const SizedBox.shrink();
                    _syncSelectedMedia(items);
                    final selected = items.firstWhere(
                      (m) => m.id == _selectedMediaId,
                      orElse: () => items.first,
                    );
                    return OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _clearHighlightsForMedia(
                                selected.id,
                                selected.originalFilename,
                              ),
                      icon: const Icon(Icons.delete_sweep_outlined),
                      label: const Text('Clear all highlights (selected video)'),
                    );
                  },
                  loading: () => const SizedBox.shrink(),
                  error: (_, __) => const SizedBox.shrink(),
                ),
                OutlinedButton.icon(
                  onPressed: _busy || _selectedHighlightIds.isEmpty
                      ? null
                      : _deleteSelectedHighlights,
                  icon: const Icon(Icons.delete_outline),
                  label: Text('Delete selected (${_selectedHighlightIds.length})'),
                ),
              ],
            ),
            if (_message != null) ...[
              const SizedBox(height: 10),
              Text(_message!, style: const TextStyle(color: AppTheme.textSecondary)),
            ],
            const SizedBox(height: 16),
            jobs.when(
              data: (items) {
                if (items.isEmpty) return const SizedBox.shrink();
                final latest = items.take(3).toList();
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceAlt,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Recent jobs', style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 8),
                      for (final job in latest)
                        Text(
                          '${job['job_type']} · ${job['status']} · ${(job['progress'] as num?)?.toStringAsFixed(0) ?? '0'}% · ${job['current_stage'] ?? ''}',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                    ],
                  ),
                );
              },
              loading: () => const SizedBox.shrink(),
              error: (_, __) => const SizedBox.shrink(),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: highlights.when(
                data: (items) {
                  final ids = items
                      .map((item) => item['id']?.toString())
                      .whereType<String>()
                      .toSet();
                  _selectedHighlightIds.removeWhere((id) => !ids.contains(id));
                  if (items.isEmpty) {
                    return const Center(
                      child: Text(
                        'No highlights yet. Run analysis on an imported video.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    );
                  }
                  return ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final id = item['id'] as String;
                      final reasons = (item['detection_reasons'] as List?) ?? [];
                      final status = (item['status']?.toString() ?? 'detected').toLowerCase();
                      final isAccepted = status == 'accepted';
                      final isRejected = status == 'rejected';
                      final isUpdating = _updatingId == id;
                      final isSelected = _selectedHighlightIds.contains(id);
                      final borderColor = isAccepted
                          ? AppTheme.accent.withOpacity(0.7)
                          : isRejected
                              ? AppTheme.danger.withOpacity(0.7)
                              : AppTheme.border;

                      return Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: borderColor, width: isAccepted || isRejected ? 1.5 : 1),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '#${index + 1}  score ${(item['score'] as num?)?.toStringAsFixed(3) ?? '0'}',
                                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                                const SizedBox(width: 6),
                                Checkbox(
                                  value: isSelected,
                                  onChanged: isUpdating || _busy
                                      ? null
                                      : (value) {
                                          setState(() {
                                            if (value == true) {
                                              _selectedHighlightIds.add(id);
                                            } else {
                                              _selectedHighlightIds.remove(id);
                                            }
                                          });
                                        },
                                ),
                                const SizedBox(width: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _statusColor(status).withOpacity(0.15),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: _statusColor(status).withOpacity(0.5),
                                    ),
                                  ),
                                  child: Text(
                                    status.toUpperCase(),
                                    style: TextStyle(
                                      color: _statusColor(status),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  '${(item['start_seconds'] as num?)?.toStringAsFixed(1)}s → ${(item['end_seconds'] as num?)?.toStringAsFixed(1)}s',
                                  style: const TextStyle(color: AppTheme.textSecondary),
                                ),
                                IconButton(
                                  tooltip: 'Delete highlight',
                                  onPressed: isUpdating
                                      ? null
                                      : () => _deleteHighlight(item),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 20,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              item['transcript_excerpt']?.toString().isNotEmpty == true
                                  ? item['transcript_excerpt'].toString()
                                  : 'No transcript excerpt',
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                for (final reason in reasons.take(6))
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.surface,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: AppTheme.border),
                                    ),
                                    child: Text(
                                      reason is Map
                                          ? '${reason['signal']}: ${reason['value']}'
                                          : '$reason',
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                if (isUpdating)
                                  const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                else
                                  Text(
                                    isAccepted
                                        ? 'Included for clip generation'
                                        : isRejected
                                            ? 'Excluded from clip generation'
                                            : 'Review this moment',
                                    style: const TextStyle(color: AppTheme.textSecondary),
                                  ),
                                const Spacer(),
                                if (!isAccepted)
                                  FilledButton.tonal(
                                    onPressed: isUpdating
                                        ? null
                                        : () => _setStatus(item, 'accepted'),
                                    child: const Text('Accept'),
                                  ),
                                if (isAccepted)
                                  FilledButton(
                                    onPressed: null,
                                    child: const Text('Accepted'),
                                  ),
                                const SizedBox(width: 8),
                                if (!isRejected)
                                  OutlinedButton(
                                    onPressed: isUpdating
                                        ? null
                                        : () => _setStatus(item, 'rejected'),
                                    child: const Text('Reject'),
                                  ),
                                if (isRejected)
                                  OutlinedButton(
                                    onPressed: null,
                                    child: const Text('Rejected'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Text('$e', style: const TextStyle(color: AppTheme.danger)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
