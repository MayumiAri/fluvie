import 'dart:io';
import 'dart:convert';

import 'package:fluvie/src/audio/encoding/audio_filter_graph.dart';
import 'package:fluvie/src/audio/encoding/audio_mix_staging.dart';
import 'package:fluvie/src/core/audio/audio_source.dart';
import 'package:fluvie/src/core/errors/fluvie_render_exception.dart';
import 'package:fluvie/src/media/render_resolver_scope.dart';
import 'package:fluvie/src/rendering/clip_audio_staging.dart';

import 'preview_audio_plan.dart';

String _ffmpegBinary(String name) =>
    name == 'ffmpeg' ? Platform.environment['FLUVIE_FFMPEG'] ?? name : name;

Future<PreviewWaveform> loadPreviewWaveform(String source, {required String ffmpeg}) async {
  final origin = audioSourceFromString(source);
  final scope = resolverScope(null);
  try {
    await scope.resolver.preResolveAudio([origin]);
    final path = scope.resolver.materializedAudioPathFor(origin);
    const rate = 12000;
    const channels = 2;
    const samplesPerBin = rate * channels ~/ PreviewWaveform.binsPerSecond;
    final process = await Process.start(_ffmpegBinary(ffmpeg), [
      '-hide_banner',
      '-loglevel',
      'error',
      '-nostdin',
      '-i',
      path,
      '-map',
      '0:a:0',
      '-ac',
      '$channels',
      '-ar',
      '$rate',
      '-f',
      's16le',
      '-',
    ]);
    final errors = process.stderr.transform(utf8.decoder).join();
    final peaks = <int>[];
    var count = 0;
    var peak = 0;
    int? lowByte;
    await for (final bytes in process.stdout) {
      for (final byte in bytes) {
        if (lowByte == null) {
          lowByte = byte;
        } else {
          final word = lowByte | byte << 8;
          final amplitude = (word >= 32768 ? word - 65536 : word).abs();
          lowByte = null;
          if (amplitude > peak) peak = amplitude;
          if (++count % samplesPerBin == 0) {
            peaks.add(peak);
            peak = 0;
          }
        }
      }
    }
    final exitCode = await process.exitCode;
    final diagnostic = await errors;
    if (exitCode != 0) throw FluvieRenderException('Waveform for "$source" failed: $diagnostic');
    if (count % samplesPerBin != 0) peaks.add(peak);
    return PreviewWaveform(peaks, count / (rate * channels));
  } finally {
    await scope.dispose();
  }
}

Future<PreparedPreviewAudio?> preparePreviewAudio(
  PreviewAudioPlan plan, {
  required String ffmpeg,
}) async {
  final binary = _ffmpegBinary(ffmpeg);
  final tracks = plan.tracks.where((track) => track.maxPlaybackSeconds != 0).toList();
  if (tracks.isEmpty && plan.clips.isEmpty) return null;
  final scope = resolverScope(null);
  final sandbox = await Directory.systemTemp.createTemp('fluvie_preview_audio_');
  Future<void> dispose() => sandbox.delete(recursive: true);
  var keep = false;
  try {
    final resolver = scope.resolver;
    final clips = [
      for (final clip in plan.clips)
        if ((await resolver.probeClip(clip.source)).hasAudio) clip,
    ];
    await resolver.preResolveAudio({
      for (final track in tracks) audioSourceFromString(track.source),
      for (final clip in clips) clipAudioSourceFor(clip.source),
    });
    final clipNodes = await stageClipAudio(
      plans: clips,
      resolver: resolver,
      sandbox: sandbox,
      fps: plan.fps,
      totalFrames: plan.totalFrames,
      clipMetadataFor: resolver.clipMetadataFor,
    );
    final mix = await stageResolvedAudioMix(
      tracks: tracks,
      resolver: resolver,
      sandbox: sandbox,
      extraNodes: clipNodes,
    );
    if (mix.isEmpty) return null;
    final labels = [for (var i = 0; i < mix.tracks.length; i++) 'a$i'];
    String graph({required bool supportsNormalize, required bool supportsDelayAll}) => [
      for (final (i, track) in mix.tracks.indexed)
        track.filterChain(inputIndex: i, label: labels[i], supportsDelayAll: supportsDelayAll),
      mix.amix!.mixChain(labels: labels, outLabel: 'mix', supportsNormalize: supportsNormalize),
    ].join(';');
    Future<ProcessResult> encode({
      required bool supportsNormalize,
      required bool supportsDelayAll,
    }) => Process.run(binary, [
      '-hide_banner',
      '-loglevel',
      'error',
      '-nostdin',
      '-y',
      for (final track in mix.tracks) ...track.inputArgs(),
      '-filter_complex',
      graph(supportsNormalize: supportsNormalize, supportsDelayAll: supportsDelayAll),
      '-map',
      '[mix]',
      '-t',
      formatFilterNumber(plan.totalFrames / plan.fps),
      '-ac',
      '2',
      '-ar',
      '48000',
      '-c:a',
      'pcm_s16le',
      'mix.wav',
    ], workingDirectory: sandbox.path);
    var result = await encode(supportsNormalize: mix.tracks.length > 1, supportsDelayAll: true);
    final diagnostic = '${result.stderr}';
    if (result.exitCode != 0 &&
        (diagnostic.contains("Option 'normalize' not found") ||
            diagnostic.contains("Option 'all' not found"))) {
      result = await encode(supportsNormalize: false, supportsDelayAll: false);
    }
    if (result.exitCode != 0) {
      throw FluvieRenderException('Preview mix failed: ${result.stderr}');
    }
    keep = true;
    return (path: '${sandbox.path}${Platform.pathSeparator}mix.wav', dispose: dispose);
  } finally {
    await scope.dispose();
    if (!keep) await dispose();
  }
}
