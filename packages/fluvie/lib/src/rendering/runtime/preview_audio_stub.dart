import 'preview_audio_plan.dart';

Future<PreparedPreviewAudio?> preparePreviewAudio(
  PreviewAudioPlan plan, {
  required String ffmpeg,
}) async => null;

Future<PreviewWaveform> loadPreviewWaveform(String source, {required String ffmpeg}) async =>
    throw UnsupportedError('Waveform decoding requires desktop FFmpeg.');
