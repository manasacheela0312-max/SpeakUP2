import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

class RecordedSpeech {
  const RecordedSpeech(this.path, this.duration);
  final String path;
  final Duration duration;
}

class VoiceCapture {
  VoiceCapture({this.onMaximumDurationReached});

  final Future<void> Function()? onMaximumDurationReached;
  final AudioRecorder _recorder = AudioRecorder();
  final Stopwatch _watch = Stopwatch();
  Timer? _cutoff;
  String? _path;
  bool _recording = false;
  bool get isRecording => _recording;

  Future<void> start() async {
    if (_recording) return;
    if (!await _recorder.hasPermission()) {
      throw StateError('Microphone permission is required to practice.');
    }
    final filename = 'speakup_${DateTime.now().microsecondsSinceEpoch}.wav';
    if (kIsWeb) {
      _path = '';
    } else {
      final directory = await getTemporaryDirectory();
      final separator =
          directory.path.endsWith('/') || directory.path.endsWith(r'\')
          ? ''
          : '/';
      _path = '${directory.path}$separator$filename';
    }
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.wav),
      path: _path!,
    );
    _watch
      ..reset()
      ..start();
    _recording = true;
    _cutoff = Timer(
      const Duration(seconds: 89),
      () => unawaited(onMaximumDurationReached?.call()),
    );
  }

  Future<RecordedSpeech> stop() async {
    if (!_recording) throw StateError('There is no active recording.');
    _cutoff?.cancel();
    _watch.stop();
    final path = await _recorder.stop() ?? _path;
    _recording = false;
    if (path == null) throw StateError('No audio recording was created.');
    return RecordedSpeech(path, _watch.elapsed);
  }

  Future<void> dispose() async {
    _cutoff?.cancel();
    if (_recording) {
      await _recorder.stop();
      _recording = false;
    }
    await _recorder.dispose();
  }
}
