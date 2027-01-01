import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/brand.dart';

import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../services/speakup_api.dart';
import '../models/account.dart';
import '../services/account_store.dart';

class PracticeScreen extends StatefulWidget {
  const PracticeScreen({
    super.key,
    this.api,
    this.plan,
    this.idToken,
    this.account,
    this.initialScenario = "casual_chat",
  });

  final Map<String, dynamic>? plan;
  final SpeakUpApi? api;
  final String? idToken;
  final AccountStore? account;
  final String initialScenario;

  @override
  State<PracticeScreen> createState() => _PracticeScreenState();
}

class _PracticeScreenState extends State<PracticeScreen> {
  final _timer = Stopwatch();
  Duration _speaking = Duration.zero;

  late final SpeakUpApi _api =
      widget.api ?? SpeakUpApi(profileId: widget.account?.uid);
  late final String _sessionId =
      'session_${DateTime.now().microsecondsSinceEpoch}';
  late final List<_ChatMessage> _messages = [
    if (widget.plan == null)
      const _ChatMessage(
        isAssistant: true,
        text: 'Namaste! Pick a scenario and tap the mic to start speaking.',
      ),
  ];

  Timer? _cutoff;
  AudioRecorder? _recorder;
  AudioPlayer? _audioPlayer;
  late String _selectedScenario = widget.initialScenario;
  String? _recordingPath;
  TurnFluency? _lastFluency;
  bool _isRecording = false;
  bool _isBusy = false;

  String? _lastAudio, _openingError;
  bool get _needsOpening => widget.plan != null && _messages.isEmpty;

  @override
  void initState() {
    super.initState();
    if (_needsOpening) _open();
  }

  Future<String?> _token() async {
    final refresh = widget.account?.tokenForOwner;
    return refresh == null ? widget.idToken : await refresh();
  }

  Future<void> _open() async {
    setState(() {
      _isBusy = true;
      _openingError = null;
    });
    try {
      final reply = await _api.start(
        _sessionId,
        _selectedScenario,
        widget.plan!,
        await _token(),
      );
      if (!mounted) return;
      setState(
        () => _messages.add(_ChatMessage(isAssistant: true, text: reply.text)),
      );
      await _playReply(reply.audio);
    } catch (e) {
      if (_needsOpening) {
        _openingError = e.toString();
      } else {
        _showError(e);
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  void dispose() {
    _cutoff?.cancel();
    final recorder = _recorder;
    if (recorder != null) {
      unawaited(recorder.dispose());
    }
    final player = _audioPlayer;
    if (player != null) {
      unawaited(player.dispose());
    }
    _api.close();
    super.dispose();
  }

  Future<String> _newRecordingPath() async {
    final filename = 'speakup_${DateTime.now().microsecondsSinceEpoch}.wav';
    if (kIsWeb) {
      return '';
    }
    final directory = await getTemporaryDirectory();
    final separator =
        directory.path.endsWith('/') || directory.path.endsWith(r'\')
        ? ''
        : '/';
    return '${directory.path}$separator$filename';
  }

  Future<void> _toggleRecording() async {
    if (_isBusy) {
      return;
    }
    if (_isRecording) {
      await _stopAndSendRecording();
    } else {
      await _startRecording();
    }
  }

  Future<void> _startRecording() async {
    setState(() => _isBusy = true);
    try {
      await _audioPlayer?.stop();
      final recorder = _recorder ??= AudioRecorder();
      if (!await recorder.hasPermission()) {
        throw StateError('Microphone permission is required to practice.');
      }
      final path = await _newRecordingPath();
      await recorder.start(
        const RecordConfig(encoder: AudioEncoder.wav),
        path: path,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _timer
          ..reset()
          ..start();
        _recordingPath = path;
        _isRecording = true;
        _cutoff = Timer(const Duration(seconds: 89), _stopAndSendRecording);
      });
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _stopAndSendRecording() async {
    _cutoff?.cancel();
    final recorder = _recorder;
    if (recorder == null) {
      return;
    }

    setState(() {
      _isRecording = false;
      _isBusy = true;
    });

    try {
      _timer.stop();
      final recordedPath = await recorder.stop() ?? _recordingPath;
      if (recordedPath == null) {
        throw StateError('No audio recording was created.');
      }
      final turn = await _api.sendTurn(
        filePath: recordedPath,
        sessionId: _sessionId,
        scenario: _selectedScenario,
        idToken: await _token(),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _messages
          ..add(_ChatMessage(isAssistant: false, text: turn.userTranscript))
          ..add(_ChatMessage(isAssistant: true, text: turn.aiReplyText));
        _speaking += _timer.elapsed;
        _lastFluency = turn.fluency;
      });
      try {
        await _playReply(turn.audioBase64);
      } catch (error) {
        _showError(error);
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  Future<void> _playReply(String audioBase64) async {
    if (audioBase64.isEmpty) {
      _lastAudio = null;
      _showError(
        'Voice output is unavailable. You can continue with the text reply.',
      );
      return;
    }
    _lastAudio = audioBase64;
    final player = _audioPlayer ??= AudioPlayer();
    try {
      await player
          .play(BytesSource(base64Decode(audioBase64), mimeType: 'audio/mpeg'))
          .timeout(const Duration(seconds: 10));
    } on TimeoutException {
      throw const SpeakUpApiException(
        'Allow sound and tap Replay to hear the question.',
      );
    }
  }

  Future<void> _endSession() async {
    if (_isRecording || _isBusy) {
      return;
    }
    setState(() {
      _isBusy = true;
    });
    try {
      final summary = await _api.getSessionSummary(
        _sessionId,
        idToken: await _token(),
      );
      if (!mounted) {
        return;
      }
      var saved = true;
      if (widget.account != null && summary.turnCount > 0) {
        try {
          await widget.account!.record(
            PracticeRecord.completed(
              _sessionId,
              _selectedScenario,
              _speaking,
              summary,
              focus: widget.plan?['focus'],
            ),
          );
        } catch (_) {
          saved = false;
          _showError(
            'Could not save your progress. Open the scorecard again to retry.',
          );
        }
        if (!mounted) return;
      }
      setState(() {
        _isBusy = false;
      });
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => _SessionScorecard(summary: summary),
      );
      if (mounted &&
          saved &&
          summary.turnCount > 0 &&
          ModalRoute.of(context)?.isCurrent == true &&
          Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  void _showError(Object error) {
    if (!mounted) {
      return;
    }
    final message = error.toString().replaceFirst('Exception: ', '');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FA),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF6F8FA),
        title: const SpeakUpBrand(),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(24),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              widget.plan == null ? 'You lead' : 'AI-led',
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
        ),
        actions: [
          if (_lastAudio != null)
            IconButton(
              tooltip: 'Replay',
              onPressed: _isBusy || _isRecording
                  ? null
                  : () async {
                      try {
                        await _playReply(_lastAudio!);
                      } catch (e) {
                        _showError(e);
                      }
                    },
              icon: const Icon(Icons.replay),
            ),
          IconButton(
            tooltip: 'View sessions',
            onPressed: _isBusy ? null : _showSessionHistory,
            icon: const Icon(Icons.history_rounded),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.plan != null || _lastFluency != null)
                    Text(_scenarioLabel(_selectedScenario))
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: 8,

                        children: scenarios.keys.map((scenario) {
                          final selected = scenario == _selectedScenario;
                          return ChoiceChip(
                            label: Text(_scenarioLabel(scenario)),
                            selected: selected,
                            onSelected: _isRecording || _isBusy
                                ? null
                                : (_) => setState(() {
                                    _selectedScenario = scenario;
                                  }),
                            selectedColor: const Color(0xFFC8D9E6),
                            labelStyle: TextStyle(
                              color: selected
                                  ? const Color(0xFF2F4156)
                                  : Colors.black87,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                            side: BorderSide(
                              color: selected
                                  ? const Color(0xFF567C8D)
                                  : const Color(0xFFE1E3EB),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _FluencyBadge(
                        icon: Icons.speed_rounded,
                        label: 'WPM',
                        value: _lastFluency == null
                            ? '—'
                            : _lastFluency!.wpm.toStringAsFixed(0),
                      ),
                      const SizedBox(width: 10),
                      _FluencyBadge(
                        icon: Icons.forum_outlined,
                        label: 'Fillers',
                        value: _lastFluency?.fillerCount.toString() ?? '—',
                      ),
                      const SizedBox(width: 10),
                      _FluencyBadge(
                        icon: Icons.tune_rounded,
                        label: 'Pace',
                        value: _lastFluency?.paceLabel ?? '—',
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: const Color(0xFFE9EAF0)),
                      ),
                      child: _needsOpening
                          ? Center(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  _openingError ??
                                      'Preparing your first question…',
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(16),
                              reverse: true,
                              itemCount: _messages.length,
                              itemBuilder: (context, index) => _ChatBubble(
                                message:
                                    _messages[_messages.length - 1 - index],
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: Column(
                      children: [
                        SizedBox(
                          width: double.infinity,
                          height: 54,
                          child: FilledButton.icon(
                            onPressed: _isBusy
                                ? null
                                : _needsOpening
                                ? _open
                                : _toggleRecording,
                            style: FilledButton.styleFrom(
                              backgroundColor: _isRecording
                                  ? const Color(0xFFCC3D55)
                                  : const Color(0xFF2F4156),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            icon: _isBusy
                                ? const SizedBox(
                                    width: 19,
                                    height: 19,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Icon(
                                    _isRecording
                                        ? Icons.stop_rounded
                                        : Icons.mic_rounded,
                                  ),
                            label: Text(
                              _isBusy
                                  ? 'Preparing your reply…'
                                  : _isRecording
                                  ? 'Stop & send'
                                  : _needsOpening
                                  ? 'Retry opening'
                                  : 'Tap to speak',
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton(
                            onPressed:
                                _isBusy ||
                                    _isRecording ||
                                    (widget.plan != null &&
                                        _lastFluency == null)
                                ? null
                                : _endSession,
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              foregroundColor: const Color(0xFF2F4156),
                              side: const BorderSide(color: Color(0xFFC8D9E6)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            child: const Text('End Session & View Scorecard'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showSessionHistory() async {
    try {
      final account = widget.account;
      final sessions = account == null
          ? await _api.getSessions(idToken: await _token())
          : (await account.history()).map((record) => record.item).toList();
      if (!mounted) {
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SpeakUpBrand(),
              Flexible(
                child: sessions.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Your completed sessions will show up here.',
                        ),
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: sessions
                            .map(
                              (session) => ListTile(
                                leading: const CircleAvatar(
                                  child: Icon(Icons.mic_none_rounded),
                                ),
                                title: Text(_scenarioLabel(session.scenario)),
                                subtitle: Text(
                                  '${session.turnCount} turns · '
                                  '${session.averageWpm.toStringAsFixed(0)} WPM',
                                ),
                                trailing: Text('${session.fluencyScore}/100'),
                              ),
                            )
                            .toList(),
                      ),
              ),
            ],
          ),
        ),
      );
    } catch (error) {
      _showError(error);
    }
  }

  String _scenarioLabel(String scenario) =>
      scenarios[scenario] ?? scenario.replaceAll('_', ' ');
}

class _ChatMessage {
  const _ChatMessage({required this.isAssistant, required this.text});

  final bool isAssistant;
  final String text;
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.message});

  final _ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final assistant = message.isAssistant;
    return Align(
      alignment: assistant ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 360),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: assistant ? const Color(0xFFF5EFEB) : const Color(0xFFC8D9E6),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: assistant
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.end,
          children: [
            Text(
              assistant ? 'SpeakUp' : 'You',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Colors.black54,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(message.text),
          ],
        ),
      ),
    );
  }
}

class _FluencyBadge extends StatelessWidget {
  const _FluencyBadge({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE9EAF0)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: const Color(0xFF2F4156)),
            const SizedBox(width: 7),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: Colors.black54),
                  ),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionScorecard extends StatelessWidget {
  const _SessionScorecard({required this.summary});

  final SessionSummary summary;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SpeakUpBrand(),
            Text(
              'Your session scorecard',
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 18),
            Center(
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 48,
                    backgroundColor: const Color(0xFFC8D9E6),
                    child: Text(
                      '${summary.fluencyScore}',
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            color: const Color(0xFF2F4156),
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Fluency score out of 100',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _SummaryChip(
                  label: 'Average pace',
                  value: '${summary.averageWpm.toStringAsFixed(0)} WPM',
                ),
                _SummaryChip(
                  label: 'Filler words',
                  value: '${summary.totalFillerWords}',
                ),
                _SummaryChip(
                  label: 'Long pauses',
                  value: '${summary.totalLongPauses}',
                ),
                if (summary.words > 0)
                  _SummaryChip(
                    label: 'Fillers per 100 words',
                    value: summary.rate.toStringAsFixed(1),
                  ),
              ],
            ),
            if (summary.words > 0) ...[
              const SizedBox(height: 16),
              const Text(
                'Score starts at 100. Pace outside 100–155 WPM costs up to 30 points. Per 100 words, fillers cost up to 40, pauses over 1.5s up to 20 and possible restarts up to 10.',
              ),
              for (final line in summary.examples)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(line),
                ),
            ],
            const SizedBox(height: 24),
            Text(
              'Grammar & phrasing upgrades',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            if (summary.grammarUpgrades.isEmpty)
              const _InfoCard(
                child: Text(
                  'Your phrasing sounded natural. Keep up the great work!',
                ),
              )
            else
              ...summary.grammarUpgrades.map(
                (upgrade) => _InfoCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        upgrade.original,
                        style: const TextStyle(
                          color: Color(0xFF8A4B57),
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        upgrade.improved,
                        style: const TextStyle(
                          color: Color(0xFF26714E),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(upgrade.reason),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 18),
            Text(
              'Your next steps',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            ...summary.coachingTips.map(
              (tip) => _InfoCard(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.auto_awesome_rounded,
                      size: 19,
                      color: Color(0xFF2F4156),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(tip)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SummaryChip extends StatelessWidget {
  const _SummaryChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFFF5EFEB),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelSmall),
          Text(
            value,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F8FA),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE9EAF0)),
      ),
      child: child,
    );
  }
}
