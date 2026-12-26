/// Source writer for a native generated preview app.
const previewSourceEditor = r'''
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

String? readPreviewSource(String path) {
  try {
    return File(path).readAsStringSync();
  } on FileSystemException {
    return null;
  }
}

String writePreviewOffset({
  required String path,
  required String entry,
  required String? snapshot,
  required int? scene,
  required int index,
  required int ownerTrackCount,
  required String asset,
  required bool sfx,
  required int previousOffset,
  required int offset,
}) {
  if (snapshot == null || readPreviewSource(path) != snapshot) {
    throw StateError('Dart source changed. Hot reload before writing the offset.');
  }
  const unsupported = 'This track is not a direct Audio constructor in the entry file.';
  final result = parseString(content: snapshot, path: path, throwIfDiagnostics: false);
  if (result.errors.isNotEmpty) throw StateError('Fix Dart syntax errors before writing.');
  final builders = result.unit.declarations.whereType<FunctionDeclaration>()
      .where((declaration) => declaration.name.lexeme == entry).toList();
  if (builders.length != 1) throw StateError(unsupported);
  final body = builders.single.functionExpression.body;
  final expression = switch (body) {
    ExpressionFunctionBody(:final expression) => expression,
    BlockFunctionBody(:final block) when block.statements.isNotEmpty &&
        block.statements.take(block.statements.length - 1).every((statement) => statement is VariableDeclarationStatement) =>
      switch (block.statements.last) {
        ReturnStatement(:final expression) => expression,
        _ => null,
      },
    _ => null,
  };
  var owner = _constructorArgs(expression, 'Video');
  if (scene != null) {
    final scenes = _named(owner, 'scenes');
    if (scenes is! ListLiteral || scenes.elements.any((element) => element is! Expression) ||
        scene >= scenes.elements.length) {
      throw StateError(unsupported);
    }
    owner = _constructorArgs(scenes.elements[scene] as Expression, 'Scene');
  }
  final audio = _named(owner, 'audio');
  if (audio is! ListLiteral || audio.elements.any((element) => element is! Expression) ||
      audio.elements.length != ownerTrackCount || index >= audio.elements.length) {
    throw StateError(unsupported);
  }
  final args = _constructorArgs(audio.elements[index] as Expression, 'Audio', sfx ? 'sfx' : 'music');
  if (args == null || args.arguments.isEmpty) throw StateError(unsupported);
  final source = args.arguments.first;
  final prior = _named(args, 'offsetFrames');
  if (source is! StringLiteral || source.stringValue != asset ||
      (prior == null ? previousOffset != 0 : int.tryParse(prior.toSource()) != previousOffset)) {
    throw StateError('The source track could not be matched to the running preview.');
  }
  final updated = prior == null
      ? snapshot.replaceRange(source.end, source.end, ', offsetFrames: $offset')
      : snapshot.replaceRange(prior.offset, prior.end, '$offset');
  final temporary = Directory(File(path).parent.path).createTempSync('.fluvie_write_');
  try {
    final pending = File('${temporary.path}${Platform.pathSeparator}source.dart');
    pending.writeAsStringSync(updated, flush: true);
    if (readPreviewSource(path) != snapshot) {
      throw StateError('Dart source changed while preparing the write.');
    }
    pending.renameSync(path);
  } finally {
    temporary.deleteSync(recursive: true);
  }
  return updated;
}

ArgumentList? _constructorArgs(Expression? expression, String type, [String? name]) {
  if (expression is ParenthesizedExpression) {
    return _constructorArgs(expression.expression, type, name);
  }
  if (expression is InstanceCreationExpression) {
    // In an unresolved AST, `const Audio.music` can be parsed as a
    // prefixed type without a separate constructor-name node.
    final parts = expression.constructorName.toSource().split('.').map((part) => part.trim()).toList();
    final suffix = name == null ? [type] : [type, name];
    if (parts.length >= suffix.length && parts.length <= suffix.length + 1 &&
        parts.skip(parts.length - suffix.length).join('.') == suffix.join('.')) {
      return expression.argumentList;
    }
  }
  if (expression is MethodInvocation) {
    final target = expression.target;
    if (name == null && (target == null || target is SimpleIdentifier) && expression.methodName.name == type) {
      return expression.argumentList;
    }
    if (name != null && target?.toSource().split('.').last == type && expression.methodName.name == name) {
      return expression.argumentList;
    }
  }
  return null;
}

Expression? _named(ArgumentList? args, String name) {
  if (args == null) return null;
  for (final arg in args.arguments.whereType<NamedExpression>()) {
    if (arg.name.label.name == name) return arg.expression;
  }
  return null;
}
''';

/// Browser build stub for local Dart source edits.
const previewSourceStub = r'''
String? readPreviewSource(String path) => null;

String writePreviewOffset({
  required String path,
  required String entry,
  required String? snapshot,
  required int? scene,
  required int index,
  required int ownerTrackCount,
  required String asset,
  required bool sfx,
  required int previousOffset,
  required int offset,
}) => throw UnsupportedError('Writing Dart source requires the native preview.');
''';
