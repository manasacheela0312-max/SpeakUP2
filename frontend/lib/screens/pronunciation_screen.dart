import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import '../models/account.dart';
import '../services/account_store.dart';
import '../services/speakup_api.dart';
import '../services/word_recorder.dart';

class PronunciationScreen extends StatefulWidget {
  const PronunciationScreen({
    super.key,
    required this.account,
    required this.history,
    this.getIdToken,
    this.player,
  });
  final AudioPlayer? player;
  final AccountStore account;
  final List<WordPractice> history;
  final Future<String?> Function()? getIdToken;
  @override
  State<PronunciationScreen> createState() => _PronunciationScreenState();
}

class _PronunciationScreenState extends State<PronunciationScreen> {
  late final api = SpeakUpApi(profileId: widget.account.uid);
  late final history = [...widget.history];
  final field = TextEditingController();
  late AudioPlayer? player = widget.player;
  WordRecorder? recorder;
  Uint8List? sample, mine;
  Timer? timer;
  bool busy = false, recording = false, logged = false;
  String? error;
  String get word => field.text.trim().replaceAll('’', "'").toLowerCase();
  bool get locked => busy || recording;

  @override
  void dispose() {
    timer?.cancel();
    if (widget.player == null) player?.dispose();
    recorder?.dispose();
    api.close();
    field.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await operation();
    } catch (e) {
      if (mounted) error = e.toString();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> log(String action) async {
    final event = WordPractice(word, DateTime.now(), action);
    await widget.account.logWord(event);
    history.insert(0, event);
  }

  Future<void> play(Uint8List data, String mime) async {
    final audio = player ??= AudioPlayer();
    await audio.stop();
    if (!mounted) return;
    try {
      await audio
          .play(BytesSource(data, mimeType: mime))
          .timeout(const Duration(seconds: 10));
    } on TimeoutException {
      throw const SpeakUpApiException(
        'Playback did not start. Allow sound and tap replay.',
      );
    }
  }

  Future<void> listen() async {
    if (word.length > 64 ||
        !RegExp(r"^[a-z]+(?:['-][a-z]+)*$").hasMatch(word)) {
      error = 'Enter one English word (up to 64 letters).';
      return;
    }

    sample ??= await api.pronounce(word, idToken: await widget.getIdToken?.call());
    if (!mounted) return;
    await play(sample!, 'audio/mpeg');
    if (!logged && mounted) {
      await log('Listened');
      logged = true;
    }
  }

  Future<void> toggle() async {
    if (recording) {
      timer?.cancel();
      recording = false;
      mine = await recorder!.stop();
      if (mounted) await log('Recorded');
    } else {
      await player?.stop();
      if (!mounted) return;
      final input = recorder ??= WordRecorder();
      await input.start();
      if (!mounted) return;
      recording = true;
      timer = Timer(const Duration(seconds: 10), () => run(toggle));
    }
  }

  void change(String value) => setState(() {
    error = null;
    logged = false;
    sample = null;
    mine = null;
  });

  @override
  Widget build(BuildContext context) {
    final revisit = reviewWords(history);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        const Text('Listen to a word, then compare it with your voice.'),
        TextField(
          controller: field,
          enabled: !locked,
          onChanged: change,
          onSubmitted: (_) => run(listen),
          decoration: const InputDecoration(
            labelText: 'English word',
            hintText: 'e.g. opportunity',
          ),
        ),
        FilledButton.icon(
          onPressed: locked ? null : () => run(listen),
          icon: const Icon(Icons.volume_up),
          label: Text(sample == null ? 'Listen' : 'Replay word'),
        ),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (sample != null) ...[
          OutlinedButton.icon(
            onPressed: busy ? null : () => run(toggle),
            icon: Icon(recording ? Icons.stop : Icons.mic_none),
            label: Text(
              recording ? 'Stop recording' : 'Record my voice · 10s max',
            ),
          ),
          if (mine != null)
            OutlinedButton.icon(
              onPressed: locked
                  ? null
                  : () => run(() => play(mine!, 'audio/wav')),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Hear my recording'),
            ),
          const Text(
            'Self-review only. Your recording stays in memory. No accuracy score is available.',
          ),
          TextButton(
            onPressed: locked
                ? null
                : () => run(
                    () => log(
                      revisit.contains(word) ? 'Reviewed' : 'Review later',
                    ),
                  ),
            child: Text(
              revisit.contains(word)
                  ? 'Remove from review'
                  : 'Practise again later',
            ),
          ),
        ],
        if (revisit.isNotEmpty)
          Wrap(
            spacing: 8,
            children: [
              for (final w in revisit)
                ActionChip(
                  label: Text(w),
                  onPressed: locked
                      ? null
                      : () {
                          field.text = w;
                          change(w);
                        },
                ),
            ],
          ),
        Text('Recent practice', style: Theme.of(context).textTheme.titleLarge),
        if (history.isEmpty)
          const Text('Words you listen to will appear here.'),
        for (final event in history.take(15))
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(event.word),
            trailing: const Icon(Icons.volume_up_outlined),
            subtitle: Text(
              '${event.action} · ${event.date.toLocal().toString().split(".").first}',
            ),
            onTap: locked
                ? null
                : () {
                    field.text = event.word;
                    change(event.word);
                    run(listen);
                  },
          ),
      ],
    );
  }
}
