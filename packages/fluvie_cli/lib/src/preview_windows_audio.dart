import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fluvie_cli/src/cli_failure.dart';
import 'package:fluvie_cli/src/process_runner.dart';
import 'package:path/path.dart' as p;

// These values match media_kit_libs_windows_audio 1.0.9, pinned in the generated
// preview app. CMake verifies the same archive before extracting it.
const _archive = 'mpv-dev-x86_64-20230924-git-652a1dd.7z';
const _release =
    'https://github.com/media-kit/libmpv-win32-audio-build/releases/download/2023-09-24';
const _digest = 'cd738e16e2a19626d7cfa48801524f8c';

/// Primes CMake with the verified mpv archive before building a Windows preview.
///
/// A shared copy survives generated app and CMake build directory cleanup.
Future<void> prepareWindowsPreviewAudio({
  required String appDir,
  required ProcessRunner runner,
  required StringSink out,
}) async {
  final cacheDir = Directory(p.join(p.dirname(appDir), '.dependencies'));
  await cacheDir.create(recursive: true);
  final cached = File(p.join(cacheDir.path, _archive));
  final buildArchive = File(p.join(appDir, 'build', 'windows', 'x64', _archive));
  if (await _matches(buildArchive)) {
    if (!await _matches(cached)) await _installArchive(buildArchive, cached);
    return;
  }
  if (!await _matches(cached)) {
    out.writeln('Downloading the Windows preview audio runtime…');
    final staging = await cacheDir.createTemp('mpv_');
    try {
      final download = File(p.join(staging.path, _archive));
      final result = await runner.run('curl.exe', [
        '--fail',
        '--silent',
        '--show-error',
        '--location',
        '--connect-timeout',
        '6',
        '--max-time',
        '18',
        '--output',
        download.path,
        '$_release/$_archive',
      ]);
      if (result.exitCode != 0) {
        throw CliFailure(
          'Could not download the Windows preview audio runtime. ${result.stderr.trim()}',
        );
      }
      if (!await _matches(download)) {
        throw const CliFailure('The Windows preview audio download failed the media_kit checksum.');
      }
      await download.rename(cached.path);
    } on ProcessException catch (error) {
      throw CliFailure(
        'Could not download the Windows preview audio runtime using curl.exe. ${error.message}',
      );
    } finally {
      await staging.delete(recursive: true);
    }
  }
  await _installArchive(cached, buildArchive);
}

Future<bool> _matches(File file) async =>
    await file.exists() && (await md5.bind(file.openRead()).first).toString() == _digest;

Future<void> _installArchive(File source, File destination) async {
  await destination.parent.create(recursive: true);
  final staging = await destination.parent.createTemp('mpv_');
  try {
    final copy = await source.copy(p.join(staging.path, _archive));
    await copy.rename(destination.path);
  } finally {
    await staging.delete(recursive: true);
  }
}
