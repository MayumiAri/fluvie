import 'dart:math' as math;

import 'package:fluvie/src/audio/audio.dart';
import 'package:fluvie/src/audio/encoding/resolved_audio_track.dart';
import 'package:fluvie/src/composition/runtime/audio_collector.dart';
import 'package:fluvie/src/composition/runtime/clip_plan_collector.dart';
import 'package:fluvie/src/composition/video.dart';
import 'package:fluvie/src/timing/time_scope_data.dart';

import 'preview_audio_stub.dart' if (dart.library.io) 'preview_audio_io.dart' as platform;

/// A staged audio file and its temporary directory lifetime.
typedef PreparedPreviewAudio = ({String path, Future<void> Function() dispose});

/// Identifies a declared lane by owner and position within its audio list.
typedef PreviewAudioLane = ({int? scene, int index, Audio audio});

/// Audio inputs resolved on the same clock as the final render.
final class PreviewAudioPlan {
  PreviewAudioPlan(Video video, {Map<int, int> offsets = const {}})
    : fps = video.fps,
      totalFrames = video.totalFrames,
      clips = collectClipAudioPlans(
        video.scenes,
        video.fps,
        sceneStartFrames: video.sceneStartFrames,
        videoFrames: video.totalFrames,
      ) {
    final positions = <int?, int>{};
    final scope = TimeScopeData(fps: fps, startFrame: 0, durationFrames: totalFrames);
    lanes = List.unmodifiable([
      for (final (:track, :sceneIndex) in collectAudioPlacements(video))
        (
          scene: sceneIndex,
          index: positions.update(sceneIndex, (n) => n + 1, ifAbsent: () => 0),
          audio: track,
        ),
    ]);
    tracks = List.unmodifiable([
      for (final (index, lane) in lanes.indexed)
        resolveAudioPlacement(
          lane.audio,
          sceneIndex: lane.scene,
          offsets: video.sceneOffsets,
          scope: scope,
          offsetFrames: offsets[index],
        ),
    ]);
  }

  final int fps;
  final int totalFrames;
  final List<ClipAudioPlan> clips;
  late final List<PreviewAudioLane> lanes;
  late final List<ResolvedAudioTrack> tracks;

  /// Effective mix inputs, for retaining an existing WAV through visual edits.
  List<Object?> get signature => [
    fps,
    totalFrames,
    for (final t in tracks)
      (
        t.source,
        t.delayMs,
        t.skipSeconds,
        t.volume,
        t.trimStartSeconds,
        t.trimEndSeconds,
        t.maxPlaybackSeconds,
        t.fadeInSeconds,
        t.fadeOutSeconds,
        t.fadeOutStartSeconds,
        t.loop,
      ),
    ...clips,
  ];

  Future<PreparedPreviewAudio?> prepare({String ffmpeg = 'ffmpeg'}) =>
      platform.preparePreviewAudio(this, ffmpeg: ffmpeg);

  /// The audio used to draw the lane, which may differ from the mix input.
  String waveformSourceAt(int index) =>
      lanes[index].audio.waveformSource ?? lanes[index].audio.source;

  PreviewWaveformTrack waveformAt(int index, PreviewWaveform envelope) =>
      PreviewWaveformTrack(envelope, tracks[index], fps: fps);
}

/// Decoded peak amplitudes in consecutive 10 ms windows.
final class PreviewWaveform {
  PreviewWaveform(List<int> peaks, this.durationSeconds) : _peaks = List.unmodifiable(peaks);

  static const binsPerSecond = 100;
  final List<int> _peaks;
  final double durationSeconds;

  static Future<PreviewWaveform> load(String source, {String ffmpeg = 'ffmpeg'}) =>
      platform.loadPreviewWaveform(source, ffmpeg: ffmpeg);

  double _peak(double start, double end) {
    if (start >= end) return 0;
    var peak = 0;
    final first = (start * binsPerSecond).floor().clamp(0, _peaks.length);
    final last = (end * binsPerSecond).ceil().clamp(first, _peaks.length);
    for (var i = first; i < last; i++) {
      peak = math.max(peak, _peaks[i]);
    }
    return peak / 32768;
  }
}

/// Maps a source envelope onto its declared lane's composition timing.
final class PreviewWaveformTrack {
  PreviewWaveformTrack(this._envelope, this._track, {required this.fps});

  final PreviewWaveform _envelope;
  final ResolvedAudioTrack _track;
  final int fps;

  /// Peak across the pixel's interval on the composition clock.
  double peakBetweenFrames(double start, double end) {
    final delay = _track.delayMs / 1000;
    final relativeStart = math.max(0.0, start / fps - delay);
    final relativeEnd = math.min(end / fps - delay, _track.maxPlaybackSeconds ?? double.infinity);
    if (relativeStart >= relativeEnd) return 0;
    final trimStart = _track.trimStartSeconds ?? 0;
    final trimEnd = math.min(_track.trimEndSeconds ?? double.infinity, _envelope.durationSeconds);
    final period = trimEnd - trimStart;
    if (period <= 0) return 0;
    final elapsedStart = relativeStart + _track.skipSeconds;
    final elapsedEnd = relativeEnd + _track.skipSeconds;
    if (!_track.loop) {
      return _envelope._peak(trimStart + elapsedStart, math.min(trimEnd, trimStart + elapsedEnd));
    }
    final width = elapsedEnd - elapsedStart;
    if (width >= period) return _envelope._peak(trimStart, trimEnd);
    final sourceStart = trimStart + elapsedStart % period;
    final sourceEnd = sourceStart + width;
    return math.max(
      _envelope._peak(sourceStart, math.min(sourceEnd, trimEnd)),
      sourceEnd <= trimEnd ? 0.0 : _envelope._peak(trimStart, trimStart + sourceEnd - trimEnd),
    );
  }
}
