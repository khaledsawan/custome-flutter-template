import 'dart:convert';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:crypto/crypto.dart';
import 'package:dart_style/dart_style.dart';
import 'package:feature_generator/src/models.dart';

const _notice = '// This section is auto-generated. Do not edit manually.';
const _checksumLabel = '// Checksum: ';
const _oldIgnore = '// ignore: unused_import';

final _formatter = DartFormatter(
  languageVersion: DartFormatter.latestLanguageVersion,
);

/// The text without what `dart format` changes: spaces, line breaks, commas.
String normalize(String text) => text.replaceAll(RegExp(r'[\s,]'), '');

String _checksum(String body) =>
    sha256.convert(utf8.encode(normalize(body))).toString().substring(0, 12);

/// A file split into its generated section and the handwritten rest.
class ManagedFile {
  ManagedFile._(this.head, this.body, this.checksum, this.tail);

  /// Imports and handwritten code before the section.
  final String head;
  final String body;

  /// Null in files of generator 1.x.
  final String? checksum;
  final String tail;

  bool get wasEdited => checksum != null && checksum != _checksum(body);

  bool get hasHandwrittenCode =>
      tail.trim().isNotEmpty || _Head.parse(head).rest.isNotEmpty;

  /// Reads [content]; null when it has no generated section.
  static ManagedFile? parse(String content, String feature, String type) {
    final text = content.replaceAll('\r\n', '\n');
    final name = '${RegExp.escape(feature)} - ${RegExp.escape(type)}';
    final starts = RegExp(
      '^// GENERATED START - $name\$',
      multiLine: true,
    ).allMatches(text).toList();
    final ends = RegExp(
      '^// GENERATED END - $name\$',
      multiLine: true,
    ).allMatches(text).toList();
    if (starts.isEmpty && ends.isEmpty) return null;
    if (starts.length != 1 ||
        ends.length != 1 ||
        ends.single.start < starts.single.end) {
      throw GeneratorException(
        'has a damaged GENERATED START/END pair; restore the file from git',
      );
    }

    var body = text.substring(starts.single.end, ends.single.start).trim();
    if (body.startsWith(_notice)) {
      body = body.substring(_notice.length).trimLeft();
    }
    String? checksum;
    if (body.startsWith(_checksumLabel)) {
      final line = body.split('\n').first;
      checksum = line.substring(_checksumLabel.length).trim();
      body = body.substring(line.length).trim();
    }
    return ManagedFile._(
      text.substring(0, starts.single.start),
      body,
      checksum,
      text.substring(ends.single.end),
    );
  }
}

/// The file with a new generated section. Code outside the section of
/// [existing] stays, with its imports.
String render({
  required String feature,
  required String type,
  required String body,
  required Set<String> imports,
  required bool markers,
  ManagedFile? existing,
}) {
  final head = _Head.parse(existing?.head ?? '');
  final keepImports = existing?.hasHandwrittenCode ?? false;
  final importLines = {
    for (final uri in imports) "import '$uri';",
    if (keepImports) ...head.imports,
  }.toList()..sort();
  final formatted = _formatter.format(body).trim();

  final content = [
    head.prefix,
    importLines.join('\n'),
    head.rest,
    if (markers) ...[
      '// GENERATED START - $feature - $type\n$_notice\n'
          '$_checksumLabel${_checksum(formatted)}',
      formatted,
      '// GENERATED END - $feature - $type',
    ] else
      formatted,
    existing?.tail.trim() ?? '',
  ].where((part) => part.isNotEmpty).join('\n\n');

  final errors = parseString(
    content: content,
    throwIfDiagnostics: false,
  ).errors;
  if (errors.isNotEmpty) {
    throw GeneratorException(
      'would not be valid Dart: ${errors.first.message}',
    );
  }
  return '$content\n';
}

/// Everything before the generated section.
class _Head {
  _Head(this.prefix, this.imports, this.rest);

  /// Comments and `library` before the first import.
  final String prefix;
  final List<String> imports;

  /// Exports, parts and code.
  final String rest;

  static _Head parse(String head) {
    final text = head
        .split('\n')
        .where((line) => line.trim() != _oldIgnore)
        .join('\n');
    final imports = parseString(
      content: text,
      throwIfDiagnostics: false,
    ).unit.directives.whereType<ImportDirective>().toList();
    if (imports.isEmpty) return _Head('', const [], text.trim());

    final rest = StringBuffer();
    var end = imports.first.offset;
    for (final directive in imports) {
      rest.write(text.substring(end, directive.offset));
      end = directive.end;
    }
    rest.write(text.substring(end));
    return _Head(text.substring(0, imports.first.offset).trim(), [
      for (final directive in imports) directive.toSource(),
    ], rest.toString().trim());
  }
}
