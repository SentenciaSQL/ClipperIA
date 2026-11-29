import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/media_asset.dart';
import '../../../core/services/backend_connection.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/section_header.dart';
import '../../video_library/presentation/video_library_providers.dart';

final clipIntelligenceRulesProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final status = ref.watch(backendConnectionProvider);
  if (status.state != BackendConnectionState.connected) return [];
  return ref.watch(apiClientProvider).listClipIntelligenceRules();
});

final clipIntelligenceRunsProvider =
    FutureProvider.family<List<Map<String, dynamic>>, String?>((ref, mediaId) async {
  final status = ref.watch(backendConnectionProvider);
  if (status.state != BackendConnectionState.connected) return [];
  return ref.watch(apiClientProvider).listClipIntelligenceRuns(mediaId: mediaId);
});

class ClipIntelligencePage extends ConsumerStatefulWidget {
  const ClipIntelligencePage({super.key});

  @override
  ConsumerState<ClipIntelligencePage> createState() =>
      _ClipIntelligencePageState();
}

class _ClipIntelligencePageState extends ConsumerState<ClipIntelligencePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  String? _selectedMediaId;
  String? _selectedRunId;
  String? _message;
  bool _busy = false;
  final Set<String> _selectedCandidateIds = <String>{};

  double _minDuration = 8;
  double _maxDuration = 45;
  double _minScore = 60;
  int _maxCandidates = 20;
  bool _enableAudio = true;
  bool _enableVisual = false;

  List<Map<String, dynamic>> _candidates = [];
  Map<String, dynamic>? _activeRun;
  int _analysisGeneration = 0;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _analysisGeneration++;
    _tabs.dispose();
    super.dispose();
  }

  void _safeSetState(VoidCallback fn) {
    if (!mounted) return;
    setState(fn);
  }

  void _syncMedia(List<MediaAsset> items) {
    if (items.isEmpty) {
      _selectedMediaId = null;
      return;
    }
    if (!items.any((m) => m.id == _selectedMediaId)) {
      _selectedMediaId = items.first.id;
    }
  }

  Future<void> _refreshAll() async {
    ref.invalidate(clipIntelligenceRulesProvider);
    ref.invalidate(clipIntelligenceRunsProvider(_selectedMediaId));
    if (_selectedRunId != null) {
      await _loadRun(_selectedRunId!);
    }
  }

  Future<void> _toggleRule(Map<String, dynamic> rule, bool value) async {
    _safeSetState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).updateClipIntelligenceRule(
            rule['id'] as String,
            {'is_active': value},
          );
      if (!mounted) return;
      ref.invalidate(clipIntelligenceRulesProvider);
      _safeSetState(() => _message = 'Rule "${rule['name']}" ${value ? 'enabled' : 'disabled'}.');
    } catch (error) {
      _safeSetState(() => _message = 'Update rule failed: $error');
    } finally {
      _safeSetState(() => _busy = false);
    }
  }

  Future<void> _createCustomRule() async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final instructionCtrl = TextEditingController();
    final categoryCtrl = TextEditingController(text: 'Custom');
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Create custom rule'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                TextField(
                  controller: categoryCtrl,
                  decoration: const InputDecoration(labelText: 'Category'),
                ),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                TextField(
                  controller: instructionCtrl,
                  minLines: 4,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    labelText: 'Natural-language instruction',
                    hintText:
                        'Example: Find moments where the guest gives practical advice for founders.',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (result != true) return;
    if (nameCtrl.text.trim().isEmpty || instructionCtrl.text.trim().isEmpty) {
      _safeSetState(() => _message = 'Name and instruction are required.');
      return;
    }
    _safeSetState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).createClipIntelligenceRule({
        'name': nameCtrl.text.trim(),
        'description': descCtrl.text.trim(),
        'category': categoryCtrl.text.trim().isEmpty
            ? 'Custom'
            : categoryCtrl.text.trim(),
        'instruction': instructionCtrl.text.trim(),
        'is_active': true,
      });
      if (!mounted) return;
      ref.invalidate(clipIntelligenceRulesProvider);
      _safeSetState(() => _message = 'Custom rule created.');
      _tabs.animateTo(0);
    } catch (error) {
      _safeSetState(() => _message = 'Create rule failed: $error');
    } finally {
      _safeSetState(() => _busy = false);
    }
  }

  Future<void> _duplicateRule(Map<String, dynamic> rule) async {
    _safeSetState(() => _busy = true);
    try {
      await ref
          .read(apiClientProvider)
          .duplicateClipIntelligenceRule(rule['id'] as String);
      if (!mounted) return;
      ref.invalidate(clipIntelligenceRulesProvider);
      _safeSetState(() => _message = 'Rule duplicated.');
    } catch (error) {
      _safeSetState(() => _message = 'Duplicate failed: $error');
    } finally {
      _safeSetState(() => _busy = false);
    }
  }

  Future<void> _deleteRule(Map<String, dynamic> rule) async {
    if (rule['is_system'] == true) {
      _safeSetState(() => _message = 'Preset rules cannot be deleted. Disable them instead.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Delete custom rule'),
        content: Text('Delete "${rule['name']}"?'),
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
    if (ok != true) return;
    _safeSetState(() => _busy = true);
    try {
      await ref
          .read(apiClientProvider)
          .deleteClipIntelligenceRule(rule['id'] as String);
      if (!mounted) return;
      ref.invalidate(clipIntelligenceRulesProvider);
      _safeSetState(() => _message = 'Custom rule deleted.');
    } catch (error) {
      _safeSetState(() => _message = 'Delete rule failed: $error');
    } finally {
      _safeSetState(() => _busy = false);
    }
  }

  Future<void> _startAnalysis(List<Map<String, dynamic>> rules) async {
    if (_selectedMediaId == null) {
      _safeSetState(() => _message = 'Select a video first.');
      return;
    }
    final activeIds = rules
        .where((r) => r['is_active'] == true)
        .map((r) => r['id'] as String)
        .toList();
    if (activeIds.isEmpty) {
      _safeSetState(() => _message = 'Enable at least one rule before analyzing.');
      return;
    }
    final generation = ++_analysisGeneration;
    _safeSetState(() {
      _busy = true;
      _message = 'Queueing AI Clip Intelligence analysis…';
      _candidates = [];
      _selectedCandidateIds.clear();
    });
    try {
      final api = ref.read(apiClientProvider);
      final queued = await api.enqueueClipIntelligenceAnalyze(
        mediaId: _selectedMediaId!,
        ruleIds: activeIds,
        config: {
          'min_duration_seconds': _minDuration,
          'max_duration_seconds': _maxDuration,
          'min_score': _minScore,
          'max_candidates': _maxCandidates,
          'enable_audio_analysis': _enableAudio,
          'enable_visual_analysis': _enableVisual,
        },
      );
      if (!mounted || generation != _analysisGeneration) return;
      final run = (queued['run'] as Map?)?.cast<String, dynamic>();
      final runId = run?['id']?.toString();
      if (runId == null) throw StateError('No analysis run returned');
      _safeSetState(() {
        _selectedRunId = runId;
        _activeRun = run;
        _message =
            'Analysis queued. If another job is running (e.g. detect_highlights), this waits in queue.';
      });
      if (mounted) _tabs.animateTo(2);
      await _pollRun(runId, generation: generation);
      if (!mounted || generation != _analysisGeneration) return;
      ref.invalidate(clipIntelligenceRunsProvider(_selectedMediaId));
    } catch (error) {
      if (!mounted || generation != _analysisGeneration) return;
      _safeSetState(() => _message = 'Analyze failed: $error');
    } finally {
      if (mounted && generation == _analysisGeneration) {
        _safeSetState(() => _busy = false);
      }
    }
  }

  Future<void> _pollRun(String runId, {required int generation}) async {
    final api = ref.read(apiClientProvider);
    for (var i = 0; i < 900; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted || generation != _analysisGeneration) return;
      final run = await api.getClipIntelligenceRun(runId);
      if (!mounted || generation != _analysisGeneration) return;
      final status = run['status']?.toString() ?? 'unknown';
      final stage = run['stage']?.toString() ?? '';
      final progress = (run['progress'] as num?)?.toDouble() ?? 0;
      final candidates = ((run['candidates'] as List?) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _safeSetState(() {
        _activeRun = run;
        _candidates = candidates;
        _message = 'Stage: $stage · ${progress.toStringAsFixed(0)}% · $status';
      });
      if (status == 'completed') {
        _safeSetState(
          () => _message =
              'Analysis completed · ${candidates.length} candidate(s).',
        );
        return;
      }
      if (status == 'failed') {
        throw StateError(run['error_message']?.toString() ?? 'Analysis failed');
      }
      if (status == 'queued') {
        _safeSetState(() {
          _message =
              'Queued behind another running job (often detect_highlights/visual_events). Waiting…';
        });
      }
    }
    throw StateError('Timed out waiting for analysis');
  }

  Future<void> _loadRun(String runId) async {
    _safeSetState(() => _busy = true);
    try {
      final run = await ref.read(apiClientProvider).getClipIntelligenceRun(runId);
      if (!mounted) return;
      final candidates = ((run['candidates'] as List?) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _safeSetState(() {
        _selectedRunId = runId;
        _activeRun = run;
        _candidates = candidates;
        _selectedCandidateIds.clear();
        _message =
            'Loaded run ${runId.substring(0, 8)}… · ${candidates.length} candidate(s).';
      });
      if (mounted) _tabs.animateTo(2);
    } catch (error) {
      _safeSetState(() => _message = 'Load run failed: $error');
    } finally {
      _safeSetState(() => _busy = false);
    }
  }

  Future<void> _updateCandidateStatus(
    Map<String, dynamic> item,
    String status,
  ) async {
    try {
      await ref.read(apiClientProvider).updateClipIntelligenceCandidate(
            item['id'] as String,
            {'status': status},
          );
      if (!mounted || _selectedRunId == null) return;
      await _loadRun(_selectedRunId!);
    } catch (error) {
      _safeSetState(() => _message = 'Update candidate failed: $error');
    }
  }

  Future<void> _sendSelectedToEditor() async {
    if (_selectedCandidateIds.isEmpty) return;
    _safeSetState(() {
      _busy = true;
      _message = 'Sending selected candidates to Clip Editor…';
    });
    try {
      final result = await ref
          .read(apiClientProvider)
          .sendClipIntelligenceCandidatesToEditor(
            _selectedCandidateIds.toList(growable: false),
          );
      if (!mounted) return;
      _safeSetState(() => _message = 'Sent ${result['count'] ?? 0} clip(s) to editor.');
      if (_selectedRunId != null) await _loadRun(_selectedRunId!);
      if (!mounted) return;
      context.go('/editor');
    } catch (error) {
      _safeSetState(() => _message = 'Send to editor failed: $error');
    } finally {
      _safeSetState(() => _busy = false);
    }
  }

  Future<void> _sendOneToEditor(Map<String, dynamic> item) async {
    _safeSetState(() => _busy = true);
    try {
      await ref
          .read(apiClientProvider)
          .sendClipIntelligenceCandidateToEditor(item['id'] as String);
      if (!mounted) return;
      _safeSetState(() => _message = 'Candidate sent to Clip Editor.');
      if (_selectedRunId != null) await _loadRun(_selectedRunId!);
      if (!mounted) return;
      context.go('/editor');
    } catch (error) {
      _safeSetState(() => _message = 'Send to editor failed: $error');
    } finally {
      _safeSetState(() => _busy = false);
    }
  }

  IconData _iconForCategory(String category) {
    final key = category.toLowerCase();
    if (key.contains('funny')) return Icons.emoji_emotions_outlined;
    if (key.contains('quote')) return Icons.format_quote;
    if (key.contains('opinion')) return Icons.forum_outlined;
    if (key.contains('surpris')) return Icons.flash_on_outlined;
    if (key.contains('motiv')) return Icons.rocket_launch_outlined;
    if (key.contains('emotion')) return Icons.favorite_outline;
    if (key.contains('controvers')) return Icons.warning_amber_outlined;
    if (key.contains('stor')) return Icons.auto_stories_outlined;
    if (key.contains('educ')) return Icons.school_outlined;
    if (key.contains('unexpect')) return Icons.shuffle;
    return Icons.psychology_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final backend = ref.watch(backendConnectionProvider);
    final media = ref.watch(mediaListProvider);
    final rules = ref.watch(clipIntelligenceRulesProvider);
    final runs = ref.watch(clipIntelligenceRunsProvider(_selectedMediaId));

    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(
            title: 'AI Clip Intelligence',
            subtitle:
                'Rule-driven semantic clipping with reviewable candidates, custom instructions, and send-to-editor.',
          ),
          const SizedBox(height: 12),
          if (backend.state != BackendConnectionState.connected)
            const Text('Connect to the backend to use AI Clip Intelligence.')
          else ...[
            media.when(
              data: (items) {
                if (items.isEmpty) {
                  return const Text(
                    'Import a video in Video Library first.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  );
                }
                _syncMedia(items);
                return Row(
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
                              width: 360,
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
                                _selectedRunId = null;
                                _activeRun = null;
                                _candidates = [];
                                _selectedCandidateIds.clear();
                              });
                              ref.invalidate(clipIntelligenceRunsProvider(id));
                            },
                    ),
                    const Spacer(),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _refreshAll,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh'),
                    ),
                  ],
                );
              },
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text('$e'),
            ),
            if (_message != null) ...[
              const SizedBox(height: 8),
              Text(_message!, style: const TextStyle(color: AppTheme.textSecondary)),
            ],
            if (_busy) const LinearProgressIndicator(),
            const SizedBox(height: 8),
            TabBar(
              controller: _tabs,
              tabs: const [
                Tab(text: 'Rule Library'),
                Tab(text: 'Analyze'),
                Tab(text: 'Candidates'),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _buildRulesTab(rules),
                  _buildAnalyzeTab(rules, runs),
                  _buildCandidatesTab(),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRulesTab(AsyncValue<List<Map<String, dynamic>>> rules) {
    return rules.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Text('$e', style: const TextStyle(color: AppTheme.danger)),
      data: (items) {
        final presets = items.where((r) => r['kind'] == 'preset').toList();
        final custom = items.where((r) => r['kind'] == 'custom').toList();
        return ListView(
          children: [
            Row(
              children: [
                Text('Preset rules', style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _busy ? null : _createCustomRule,
                  icon: const Icon(Icons.add),
                  label: const Text('New custom rule'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final rule in presets) _ruleCard(rule),
              ],
            ),
            const SizedBox(height: 24),
            Text('Custom rules', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            if (custom.isEmpty)
              const Text(
                'No custom rules yet. Create one with a natural-language instruction.',
                style: TextStyle(color: AppTheme.textSecondary),
              )
            else
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final rule in custom) _ruleCard(rule),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _ruleCard(Map<String, dynamic> rule) {
    final active = rule['is_active'] == true;
    final category = rule['category']?.toString() ?? 'Rule';
    return Container(
      width: 340,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: active ? AppTheme.accent.withOpacity(0.6) : AppTheme.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_iconForCategory(category), size: 20, color: AppTheme.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  rule['name']?.toString() ?? 'Rule',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              Switch(
                value: active,
                onChanged: _busy ? null : (v) => _toggleRule(rule, v),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            rule['description']?.toString() ?? '',
            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Text(
            'Min score ${(rule['min_score'] as num?)?.toStringAsFixed(0) ?? '60'} · '
            '${(rule['min_duration_seconds'] as num?)?.toStringAsFixed(0) ?? '8'}-'
            '${(rule['max_duration_seconds'] as num?)?.toStringAsFixed(0) ?? '45'}s',
            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton(
                onPressed: _busy ? null : () => _duplicateRule(rule),
                child: const Text('Duplicate'),
              ),
              if (rule['is_system'] != true)
                TextButton(
                  onPressed: _busy ? null : () => _deleteRule(rule),
                  child: const Text('Delete'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAnalyzeTab(
    AsyncValue<List<Map<String, dynamic>>> rules,
    AsyncValue<List<Map<String, dynamic>>> runs,
  ) {
    return ListView(
      children: [
        Text('Analysis configuration', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        Wrap(
          spacing: 24,
          runSpacing: 12,
          children: [
            _sliderBox(
              label: 'Min duration (${_minDuration.toStringAsFixed(0)}s)',
              value: _minDuration,
              min: 4,
              max: 30,
              onChanged: (v) => setState(() => _minDuration = v),
            ),
            _sliderBox(
              label: 'Max duration (${_maxDuration.toStringAsFixed(0)}s)',
              value: _maxDuration,
              min: 15,
              max: 90,
              onChanged: (v) => setState(() => _maxDuration = v),
            ),
            _sliderBox(
              label: 'Min score (${_minScore.toStringAsFixed(0)})',
              value: _minScore,
              min: 40,
              max: 95,
              onChanged: (v) => setState(() => _minScore = v),
            ),
            _sliderBox(
              label: 'Max candidates ($_maxCandidates)',
              value: _maxCandidates.toDouble(),
              min: 5,
              max: 40,
              divisions: 35,
              onChanged: (v) => setState(() => _maxCandidates = v.round()),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Audio analysis (complementary evidence)'),
          value: _enableAudio,
          onChanged: _busy ? null : (v) => setState(() => _enableAudio = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Visual analysis (optional, higher GPU use)'),
          value: _enableVisual,
          onChanged: _busy ? null : (v) => setState(() => _enableVisual = v),
        ),
        const SizedBox(height: 8),
        rules.when(
          data: (items) {
            final active = items.where((r) => r['is_active'] == true).length;
            return FilledButton.icon(
              onPressed: _busy ? null : () => _startAnalysis(items),
              icon: const Icon(Icons.psychology_alt_outlined),
              label: Text(
                _busy
                    ? 'Analyzing…'
                    : 'Run analysis with $active active rule(s)',
              ),
            );
          },
          loading: () => const CircularProgressIndicator(),
          error: (e, _) => Text('$e'),
        ),
        const SizedBox(height: 24),
        Text('Previous analyses', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        runs.when(
          data: (items) {
            if (items.isEmpty) {
              return const Text(
                'No previous runs for this video.',
                style: TextStyle(color: AppTheme.textSecondary),
              );
            }
            return Column(
              children: [
                for (final run in items)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${run['status']} · ${(run['progress'] as num?)?.toStringAsFixed(0) ?? '0'}% · ${run['stage'] ?? ''}',
                    ),
                    subtitle: Text(run['created_at']?.toString() ?? run['id']?.toString() ?? ''),
                    trailing: TextButton(
                      onPressed: _busy
                          ? null
                          : () => _loadRun(run['id'] as String),
                      child: const Text('Open'),
                    ),
                  ),
              ],
            );
          },
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Text('$e'),
        ),
        if (_activeRun != null) ...[
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.border),
            ),
            child: Text(
              'Active run: ${_activeRun!['stage'] ?? ''} · '
              '${(_activeRun!['progress'] as num?)?.toStringAsFixed(0) ?? 0}% · '
              '${_activeRun!['status']}',
            ),
          ),
        ],
      ],
    );
  }

  Widget _sliderBox({
    required String label,
    required double value,
    required double min,
    required double max,
    int? divisions,
    required ValueChanged<double> onChanged,
  }) {
    return SizedBox(
      width: 280,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions ?? (max - min).round(),
            onChanged: _busy ? null : onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildCandidatesTab() {
    if (_candidates.isEmpty) {
      return const Center(
        child: Text(
          'No candidates yet. Run an analysis or open a previous run.',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }
    return Column(
      children: [
        Row(
          children: [
            Text(
              '${_candidates.length} candidate(s)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: _busy || _selectedCandidateIds.isEmpty
                  ? null
                  : _sendSelectedToEditor,
              icon: const Icon(Icons.content_cut),
              label: Text('Send selected (${_selectedCandidateIds.length})'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView.separated(
            itemCount: _candidates.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = _candidates[index];
              final id = item['id'] as String;
              final selected = _selectedCandidateIds.contains(id);
              final cats = ((item['categories'] as List?) ?? []).map((e) => '$e').toList();
              final evidence = (item['evidence'] as Map?)?.cast<String, dynamic>() ?? {};
              final breakdown =
                  (item['score_breakdown'] as Map?)?.cast<String, dynamic>() ?? {};
              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Checkbox(
                          value: selected,
                          onChanged: _busy
                              ? null
                              : (v) {
                                  setState(() {
                                    if (v == true) {
                                      _selectedCandidateIds.add(id);
                                    } else {
                                      _selectedCandidateIds.remove(id);
                                    }
                                  });
                                },
                        ),
                        Expanded(
                          child: Text(
                            item['title']?.toString() ?? 'Candidate',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text(
                          'score ${(item['score'] as num?)?.toStringAsFixed(1) ?? '0'}',
                          style: const TextStyle(color: AppTheme.accent),
                        ),
                      ],
                    ),
                    Text(
                      '${(item['start_seconds'] as num?)?.toStringAsFixed(1)}s → '
                      '${(item['end_seconds'] as num?)?.toStringAsFixed(1)}s · '
                      '${(item['duration_seconds'] as num?)?.toStringAsFixed(1)}s · '
                      '${item['status']}',
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final cat in cats)
                          Chip(
                            label: Text(cat),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(item['transcript_excerpt']?.toString() ?? 'No transcript excerpt'),
                    const SizedBox(height: 6),
                    Text(
                      item['explanation']?.toString() ?? '',
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Evidence: source=${evidence['source'] ?? '-'}, '
                      'audio=${evidence['audio_intensity'] ?? '-'}, '
                      'visual=${evidence['visual_score'] ?? '-'} · '
                      'Breakdown: semantic=${breakdown['semantic'] ?? '-'}, '
                      'audio=${breakdown['audio'] ?? '-'}, visual=${breakdown['visual'] ?? '-'}',
                      style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonal(
                          onPressed: _busy ? null : () => _sendOneToEditor(item),
                          child: const Text('Send to editor'),
                        ),
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => _updateCandidateStatus(item, 'favorite'),
                          child: const Text('Favorite'),
                        ),
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => _updateCandidateStatus(item, 'discarded'),
                          child: const Text('Discard'),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
