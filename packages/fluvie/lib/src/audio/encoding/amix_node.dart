import 'package:fluvie/src/audio/encoding/audio_filter_graph.dart';
import 'package:fluvie/src/rendering/encoding/audio_graph_nodes.dart';
import 'package:meta/meta.dart';

/// The mixdown stage of the encoder audio graph: combines
/// every per-track pad into one stream and applies the master volume.
///
/// Each `AudioTrackNode` emits a labelled pad; the [AmixNode] consumes all
/// [inputCount] of them through `amix=inputs=N:normalize=0` (normalize off so a
/// track's authored gain is preserved, not auto-attenuated) and a final master
/// `volume`, then pads with silence so the video determines the output length.
/// The arg builder maps the resulting pad as the audio
/// stream. Like the track node it serializes typed values only, never a shell
/// string.
///
/// `AudioTrackNode` is named in prose, not as a doc link, to avoid an import
/// cycle.
@immutable
final class AmixNode implements FfmpegAudioMix {
  /// Creates a mix over [inputCount] track pads, scaled by [masterVolume].
  const AmixNode({required this.inputCount, this.masterVolume = 1})
    : assert(inputCount >= 1, 'amix needs at least one input');

  /// How many labelled track pads feed the mix.
  final int inputCount;

  /// The linear gain applied to the mixed stream (`1` leaves it untouched).
  final double masterVolume;

  /// The `-filter_complex` chain reading every pad in [labels] and producing
  /// the single [outLabel] pad. The number of [labels] must equal [inputCount].
  @override
  String mixChain({
    required List<String> labels,
    required String outLabel,
    bool supportsNormalize = true,
  }) {
    if (labels.length != inputCount) {
      throw ArgumentError.value(
        labels,
        'labels',
        'must supply exactly $inputCount pad label(s) to match inputCount',
      );
    }
    final volume = formatFilterNumber(masterVolume);
    if (!supportsNormalize) {
      if (inputCount == 1) return '[${labels.single}]volume=$volume,apad[$outLabel]';
      // Older builds divide by the number of active inputs. Keep every input
      // active with silence so the divisor is constant, then undo it.
      final padded = [for (final label in labels) '${label}_padded'];
      final inputs = padded.map((label) => '[$label]').join();
      final gain = formatFilterNumber(masterVolume * inputCount);
      return [
        for (var i = 0; i < labels.length; i++) '[${labels[i]}]apad[${padded[i]}]',
        '${inputs}amix=inputs=$inputCount:dropout_transition=0,volume=$gain[$outLabel]',
      ].join(';');
    }
    final inputs = labels.map((label) => '[$label]').join();
    return '${inputs}amix=inputs=$inputCount:normalize=0,volume=$volume,apad[$outLabel]';
  }
}
