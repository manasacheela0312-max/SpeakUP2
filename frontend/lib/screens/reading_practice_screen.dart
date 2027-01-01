import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models/account.dart';
import '../models/practice_modes.dart';
import '../services/account_store.dart';
import '../services/speakup_api.dart';
import '../services/voice_capture.dart';
import '../widgets/brand.dart';

enum ReadingDisplayMode { fullParagraph, lineByLine }

final _readingWordPattern = RegExp(r"[^\W_]+(?:['’][^\W_]+)*", unicode: true);

class ReadingPracticeScreen extends StatefulWidget {
  const ReadingPracticeScreen({
    super.key,
    required this.account,
    this.api,
    this.passages,
    this.initialSpeed = 1,
  });

  final AccountStore account;
  final SpeakUpApi? api;
  final List<ReadingPassage>? passages;
  final double initialSpeed;

  @override
  State<ReadingPracticeScreen> createState() => _ReadingPracticeScreenState();
}

class _ReadingPracticeScreenState extends State<ReadingPracticeScreen> {
  late final SpeakUpApi _api =
      widget.api ?? SpeakUpApi(profileId: widget.account.uid);
  late final bool _ownsApi = widget.api == null;
  late final VoiceCapture _capture = VoiceCapture(
    onMaximumDurationReached: _finishRecording,
  );
  late Future<List<ReadingPassage>> _passages = widget.passages == null
      ? _api.getReadingPassages()
      : Future.value(widget.passages!);
  final _readingScroll = ScrollController();
  final _activeLineKey = GlobalKey();
  ReadingPassage? _selected;
  ReadingEvaluation? _evaluation;
  ReadingDisplayMode _displayMode = ReadingDisplayMode.fullParagraph;
  double _speed = 1;
  int _activeWord = -1, _activeLine = 0;
  Timer? _guideTimer;
  bool _guiding = false, _recording = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _speed = [0.75, 1.0, 1.25, 1.5].contains(widget.initialSpeed)
        ? widget.initialSpeed
        : 1;
  }

  @override
  void dispose() {
    _guideTimer?.cancel();
    _readingScroll.dispose();
    unawaited(_capture.dispose());
    if (_ownsApi) _api.close();
    super.dispose();
  }

  void _reload() => setState(() {
    _passages = _api.getReadingPassages();
  });

  List<_ReadingLine> _lines(String text) {
    final lines = <_ReadingLine>[];
    final sentences = text.split(RegExp(r'(?<=[.!?])\s+'));
    var wordOffset = 0;
    for (final sentence in sentences) {
      final trimmed = sentence.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      lines.add(
        _ReadingLine(
          trimmed,
          wordOffset,
          _readingWordPattern.allMatches(trimmed).length,
        ),
      );
      wordOffset += _readingWordPattern.allMatches(trimmed).length;
    }
    return lines;
  }

  int get _wordCount => _selected == null
      ? 0
      : _readingWordPattern.allMatches(_selected!.text).length;

  void _startGuide() {
    if (_wordCount == 0) return;
    _guideTimer?.cancel();
    setState(() {
      _guiding = true;
      _activeWord = 0;
      _activeLine = 0;
    });
    final interval = Duration(
      milliseconds: max(180, (60000 / (150 * _speed)).round()),
    );
    _guideTimer = Timer.periodic(interval, (_) {
      if (_activeWord >= _wordCount - 1) {
        _stopGuide();
        return;
      }
      setState(() {
        _activeWord++;
        if (_displayMode == ReadingDisplayMode.lineByLine) {
          final lines = _lines(_selected!.text);
          _activeLine = lines.indexWhere(
            (line) =>
                _activeWord >= line.startWord &&
                _activeWord < line.startWord + line.wordCount,
          );
        }
      });
      if (_displayMode == ReadingDisplayMode.lineByLine) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final currentContext = _activeLineKey.currentContext;
          if (currentContext != null) {
            Scrollable.ensureVisible(
              currentContext,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeInOut,
              alignment: 0.4,
            );
          }
        });
      }
    });
  }

  void _stopGuide() {
    _guideTimer?.cancel();
    if (mounted) setState(() => _guiding = false);
  }

  void _toggleGuide() {
    if (_guiding) {
      _stopGuide();
    } else {
      _startGuide();
    }
  }

  Future<void> _toggleRecording() async {
    if (_busy) return;
    if (_capture.isRecording) {
      await _finishRecording();
      return;
    }
    _stopGuide();
    setState(() => _busy = true);
    try {
      await _capture.start();
      if (mounted) setState(() => _recording = true);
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
      final passage = _selected;
      if (passage == null) throw StateError('Choose a passage first.');
      final result = await _api.evaluateReading(
        idToken: await widget.account.tokenForOwner?.call(),
        filePath: speech.path,
        passageId: passage.id,
        durationSeconds: speech.duration.inMilliseconds / 1000,
      );
      if (!mounted) return;
      final sessionId =
          result.sessionId ??
          'reading_${DateTime.now().microsecondsSinceEpoch}';
      await widget.account.record(
        PracticeRecord(
          SessionHistoryItem(
            sessionId: sessionId,
            scenario: 'reading_practice',
            turnCount: 1,
            averageWpm: result.wpm,
            fluencyScore: result.accuracyPercent.round(),
            lastActiveAt: DateTime.now(),
          ),
          speech.duration,
          const [],
          mode: 'reading',
          metrics: {
            'words': result.words.length,
            'accuracy_percent': result.accuracyPercent,
            'missed_words': result.missedWordCount,
            'mispronounced_words': result.mispronouncedCount,
          },
        ),
      );
      if (mounted) {
        setState(() {
          _evaluation = result;
          _activeWord = -1;
        });
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _tryAgain() {
    _stopGuide();
    setState(() {
      _evaluation = null;
      _activeWord = -1;
      _activeLine = 0;
    });
  }

  void _showError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error.toString())));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<ReadingPassage>>(
    future: _passages,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Reading passages are unavailable.'),
              TextButton(onPressed: _reload, child: const Text('Try again')),
            ],
          ),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final passages = snapshot.data!;
      if (passages.isEmpty) {
        return const Center(child: Text('No passages yet.'));
      }
      _selected ??= passages.first;
      final passage = _selected!;
      final lines = _lines(passage.text);
      return Align(
        alignment: Alignment.topCenter,
        child: SingleChildScrollView(
          controller: _readingScroll,
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Text(
                  'Read aloud',
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                DropdownButtonFormField<ReadingPassage>(
                  initialValue: passage,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Choose a passage',
                  ),
                  items: [
                    for (final item in passages)
                      DropdownMenuItem(
                        value: item,
                        child: Text('${item.difficulty} · ${item.title}'),
                      ),
                  ],
                  onChanged: _busy || _recording
                      ? null
                      : (value) => setState(() {
                          _selected = value;
                          _evaluation = null;
                          _activeWord = -1;
                        }),
                ),
                SegmentedButton<ReadingDisplayMode>(
                  segments: const [
                    ButtonSegment(
                      value: ReadingDisplayMode.fullParagraph,
                      label: Text('Full Paragraph'),
                    ),
                    ButtonSegment(
                      value: ReadingDisplayMode.lineByLine,
                      label: Text('Line by Line'),
                    ),
                  ],
                  selected: {_displayMode},
                  onSelectionChanged: _busy || _recording
                      ? null
                      : (selection) {
                          setState(() {
                            _displayMode = selection.first;
                            _activeLine = 0;
                          });
                          if (_guiding) _startGuide();
                        },
                ),
                Row(
                  children: [
                    const Expanded(child: Text('Reading pace')),
                    DropdownButton<double>(
                      value: _speed,
                      items: const [
                        DropdownMenuItem(value: 0.75, child: Text('0.75x')),
                        DropdownMenuItem(value: 1.0, child: Text('1x')),
                        DropdownMenuItem(value: 1.25, child: Text('1.25x')),
                        DropdownMenuItem(value: 1.5, child: Text('1.5x')),
                      ],
                      onChanged: _busy || _recording
                          ? null
                          : (value) {
                              setState(() => _speed = value ?? 1);
                              if (_guiding) _startGuide();
                            },
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _busy || _recording ? null : _toggleGuide,
                      child: Text(_guiding ? 'Pause guide' : 'Start guide'),
                    ),
                  ],
                ),
                _passageCard(passage, lines),
                if (_evaluation == null)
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
                          ? 'Checking your reading…'
                          : _recording
                          ? 'Stop & check reading'
                          : 'Record reading',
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

  Widget _passageCard(ReadingPassage passage, List<_ReadingLine> lines) {
    final result = _evaluation;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E9EF)),
      ),
      child: _displayMode == ReadingDisplayMode.fullParagraph
          ? ReadingWordDiffText(
              text: passage.text,
              startWord: 0,
              activeWord: _guiding ? _activeWord : -1,
              evaluation: result,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(height: 1.8, color: navy, fontSize: 18),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                for (int i = 0; i < lines.length; i++)
                  Container(
                    key: i == _activeLine ? _activeLineKey : null,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: i == _activeLine && _guiding ? sky : null,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: ReadingWordDiffText(
                      text: lines[i].text,
                      startWord: lines[i].startWord,
                      evaluation: result,
                      activeWord: _guiding ? _activeWord : -1,
                      style: Theme.of(context).textTheme.bodyLarge
                          ?.copyWith(height: 1.6, color: navy, fontSize: 18),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _resultCard(ReadingEvaluation result) => Container(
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
          'Reading scorecard',
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
        Wrap(
          spacing: 8,
          children: [
            Chip(
              label: Text(
                '${result.accuracyPercent.toStringAsFixed(0)}% accuracy',
              ),
            ),
            Chip(label: Text('${result.wpm.toStringAsFixed(0)} WPM')),
            Chip(label: Text('${result.totalIssueCount} word issues')),
          ],
        ),
        if (result.extraWords.isNotEmpty)
          Text('Extra words heard: ${result.extraWords.join(', ')}'),
        FilledButton.tonal(
          onPressed: _tryAgain,
          child: const Text('Try Again'),
        ),
      ],
    ),
  );
}

class _ReadingLine {
  const _ReadingLine(this.text, this.startWord, this.wordCount);
  final String text;
  final int startWord, wordCount;
}

class ReadingWordDiffText extends StatelessWidget {
  const ReadingWordDiffText({
    super.key,
    required this.text,
    required this.startWord,
    required this.activeWord,
    required this.style,
    this.evaluation,
  });

  final String text;
  final int startWord, activeWord;
  final TextStyle? style;
  final ReadingEvaluation? evaluation;

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var previous = 0, wordIndex = startWord;
    for (final match in _readingWordPattern.allMatches(text)) {
      if (match.start > previous) {
        spans.add(TextSpan(text: text.substring(previous, match.start)));
      }
      final word = match.group(0)!;
      final compared =
          evaluation != null && wordIndex < evaluation!.words.length
          ? evaluation!.words[wordIndex]
          : null;
      final active = wordIndex == activeWord;
      final wordStyle = TextStyle(
        color: switch (compared?.status) {
          'correct' => const Color(0xFF26714E),
          'incorrect' => const Color(0xFFB33E4F),
          'missed' => const Color(0xFF9C771B),
          _ => active ? navy : null,
        },
        fontWeight: compared != null || active ? FontWeight.w700 : null,
        backgroundColor: active ? sky : null,
      );
      if (compared?.status == 'incorrect' || compared?.status == 'missed') {
        final label = compared!.status == 'missed'
            ? 'Missed word'
            : 'Heard: ${compared.heardWord ?? 'different word'}';
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: Tooltip(
              message: label,
              child: Text(word, style: wordStyle),
            ),
          ),
        );
      } else {
        spans.add(TextSpan(text: word, style: wordStyle));
      }
      previous = match.end;
      wordIndex++;
    }
    if (previous < text.length) {
      spans.add(TextSpan(text: text.substring(previous)));
    }
    return RichText(
      text: TextSpan(style: style, children: spans),
    );
  }
}
