import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/account.dart';
import '../models/practice_modes.dart';
import '../services/account_store.dart';
import '../services/speakup_api.dart';
import '../services/voice_capture.dart';
import '../widgets/brand.dart';

class ScenarioPracticeScreen extends StatefulWidget {
  const ScenarioPracticeScreen({
    super.key,
    required this.account,
    this.api,
    this.prompts,
  });

  final AccountStore account;
  final SpeakUpApi? api;
  final List<ScenarioPrompt>? prompts;

  @override
  State<ScenarioPracticeScreen> createState() => _ScenarioPracticeScreenState();
}

class _ScenarioPracticeScreenState extends State<ScenarioPracticeScreen> {
  late final SpeakUpApi _api =
      widget.api ?? SpeakUpApi(profileId: widget.account.uid);
  late final bool _ownsApi = widget.api == null;
  late final VoiceCapture _capture = VoiceCapture(
    onMaximumDurationReached: _finishRecording,
  );
  late Future<List<ScenarioPrompt>> _prompts = widget.prompts == null
      ? _api.getScenarioPrompts()
      : Future.value(widget.prompts!);
  ScenarioPrompt? _selected;
  ScenarioEvaluation? _evaluation;
  int _prepSeconds = 15, _prepRemaining = 0;
  Timer? _prepTimer;
  bool _recording = false, _busy = false;

  @override
  void dispose() {
    _prepTimer?.cancel();
    unawaited(_capture.dispose());
    if (_ownsApi) _api.close();
    super.dispose();
  }

  void _reload() => setState(() {
    _prompts = _api.getScenarioPrompts();
  });

  void _beginPreparation() {
    _prepTimer?.cancel();
    if (_prepSeconds == 0) return;
    setState(() => _prepRemaining = _prepSeconds);
    _prepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_prepRemaining <= 1) {
        timer.cancel();
        if (mounted) setState(() => _prepRemaining = 0);
      } else {
        setState(() => _prepRemaining--);
      }
    });
  }

  Future<void> _toggleRecording() async {
    if (_busy) return;
    if (_capture.isRecording) {
      await _finishRecording();
      return;
    }
    setState(() => _busy = true);
    try {
      await _capture.start();
      if (!mounted) return;
      setState(() {
        _evaluation = null;
        _recording = true;
      });
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finishRecording() async {
    if (!_capture.isRecording || _busy) return;
    setState(() {
      _recording = false;
      _busy = true;
    });
    try {
      final speech = await _capture.stop();
      final prompt = _selected;
      if (prompt == null) throw StateError('Choose a prompt first.');
      final result = await _api.evaluateScenario(
        idToken: await widget.account.tokenForOwner?.call(),
        filePath: speech.path,
        promptId: prompt.id,
      );
      if (!mounted) return;
      final wordCount = result.transcript.trim().isEmpty
          ? 0
          : result.transcript.trim().split(RegExp(r'\s+')).length;
      final sessionId =
          result.sessionId ??
          'scenario_${DateTime.now().microsecondsSinceEpoch}';
      await widget.account.record(
        PracticeRecord(
          SessionHistoryItem(
            sessionId: sessionId,
            scenario: prompt.id,
            turnCount: 1,
            averageWpm: result.wpm,
            fluencyScore: result.overallScore,
            lastActiveAt: DateTime.now(),
          ),
          speech.duration,
          result.feedback,
          mode: 'scenario',
          metrics: {
            'words': wordCount,
            'rate': wordCount == 0 ? 0 : result.fillerCount * 100 / wordCount,
            'fillers': {'spoken filler': result.fillerCount},
            'relevance': result.relevanceScore,
          },
        ),
      );
      if (mounted) setState(() => _evaluation = result);
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error.toString())));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<ScenarioPrompt>>(
    future: _prompts,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Scenario prompts are unavailable.'),
              TextButton(onPressed: _reload, child: const Text('Try again')),
            ],
          ),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final prompts = snapshot.data!;
      if (prompts.isEmpty) return const Center(child: Text('No prompts yet.'));
      _selected ??= prompts.first;
      final prompt = _selected!;
      return Align(
        alignment: Alignment.topCenter,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Text(
                  'Speak about a scenario',
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                DropdownButtonFormField<ScenarioPrompt>(
                  initialValue: prompt,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Choose a prompt',
                  ),
                  items: [
                    for (final item in prompts)
                      DropdownMenuItem(
                        value: item,
                        child: Text(
                          '${item.kind == 'picture' ? 'Picture · ' : ''}${item.title}',
                        ),
                      ),
                  ],
                  onChanged: _busy || _recording
                      ? null
                      : (value) => setState(() {
                          _selected = value;
                          _evaluation = null;
                        }),
                ),
                if (prompt.kind == 'picture' && prompt.imageUrl != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: Image.network(
                        prompt.imageUrl!,
                        fit: BoxFit.cover,
                        semanticLabel: prompt.title,
                        errorBuilder: (_, _, _) => Container(
                          color: sky,
                          alignment: Alignment.center,
                          child: const Icon(Icons.image_not_supported_outlined),
                        ),
                      ),
                    ),
                  ),
                _promptCard(prompt),
                Row(
                  children: [
                    const Expanded(child: Text('Preparation time')),
                    DropdownButton<int>(
                      value: _prepSeconds,
                      items: const [
                        DropdownMenuItem(value: 0, child: Text('Off')),
                        DropdownMenuItem(value: 15, child: Text('15 sec')),
                        DropdownMenuItem(value: 30, child: Text('30 sec')),
                      ],
                      onChanged: _recording || _busy
                          ? null
                          : (value) =>
                                setState(() => _prepSeconds = value ?? 0),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _recording || _busy || _prepRemaining > 0
                          ? null
                          : _beginPreparation,
                      child: Text(
                        _prepRemaining > 0
                            ? 'Prepare · $_prepRemaining'
                            : 'Prepare',
                      ),
                    ),
                  ],
                ),
                FilledButton.icon(
                  onPressed: _busy ? null : _toggleRecording,
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          _recording ? Icons.stop_rounded : Icons.mic_rounded,
                        ),
                  label: Text(
                    _busy
                        ? 'Evaluating your response…'
                        : _recording
                        ? 'Stop & get feedback'
                        : 'Record your response',
                  ),
                ),
                if (_evaluation != null) _resultCard(_evaluation!),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _promptCard(ScenarioPrompt prompt) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFE2E9EF)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Text(prompt.prompt, style: Theme.of(context).textTheme.titleMedium),
        Text(
          prompt.guidingQuestion,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: teal),
        ),
      ],
    ),
  );

  Widget _resultCard(ScenarioEvaluation result) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: beige,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Text(
          'Your scorecard · ${result.overallScore}/100',
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
        Wrap(
          spacing: 8,
          children: [
            Chip(label: Text('${result.wpm.toStringAsFixed(0)} WPM')),
            Chip(label: Text('${result.fillerCount} fillers')),
            Chip(label: Text('Fluency ${result.fluencyScore}')),
            Chip(label: Text('Relevance ${result.relevanceScore}')),
          ],
        ),
        const Text('Transcript'),
        Text(result.transcript),
        for (final tip in result.feedback)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.auto_awesome, color: teal),
            title: Text(tip),
          ),
      ],
    ),
  );
}
