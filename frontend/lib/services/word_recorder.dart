import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

/// Short mono clips stay in memory and never enter the conversation upload path.
class WordRecorder {
  final _recorder = AudioRecorder();
  final _samples = BytesBuilder();
  StreamSubscription<Uint8List>? _stream;
  Object? _error;

  Future<void> start() async {
    if (!await _recorder.hasPermission()) {
      throw StateError('Allow microphone access to record.');
    }
    _samples.clear();
    _error = null;
    final audio = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        numChannels: 1,
        sampleRate: 16000,
      ),
    );
    _stream = audio.listen(_samples.add, onError: (Object e) => _error = e);
  }

  Future<Uint8List> stop() async {
    await _recorder.stop();
    await _stream?.cancel();
    if (_error != null) throw _error!;
    final pcm = _samples.takeBytes();
    if (pcm.length < 6400) {
      throw StateError('Recording too short. Please try again.');
    }
    final samples = ByteData.sublistView(pcm);
    var audible = 0;
    for (int i = 0; i + 1 < pcm.length; i += 2) {
      if (samples.getInt16(i, Endian.little).abs() > 150) audible++;
    }
    if (audible < 160) {
      throw StateError('Very quiet recording. Move closer and try again.');
    }
    return wave(pcm);
  }

  static Uint8List wave(Uint8List pcm) {
    final header = ByteData(44)
      ..setUint32(0, 0x52494646) // RIFF
      ..setUint32(4, 36 + pcm.length, Endian.little)
      ..setUint32(8, 0x57415645)
      ..setUint32(12, 0x666d7420)
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, 16000, Endian.little)
      ..setUint32(28, 32000, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(36, 0x64617461)
      ..setUint32(40, pcm.length, Endian.little);
    return (BytesBuilder()
          ..add(header.buffer.asUint8List())
          ..add(pcm))
        .takeBytes();
  }

  Future<void> dispose() async {
    await _stream?.cancel();
    await _recorder.dispose();
  }
}
