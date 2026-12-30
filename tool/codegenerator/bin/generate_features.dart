import 'dart:io';

import 'package:args/args.dart';
import 'package:feature_generator/feature_generator.dart';
import 'package:path/path.dart' as path;

void main(List<String> args) {
  final tool = path.dirname(path.dirname(Platform.script.toFilePath()));
  final parser = ArgParser()
    ..addOption(
      'config',
      abbr: 'c',
      help: 'Settings file.',
      defaultsTo: path.join(tool, 'config.yaml'),
    )
    ..addOption(
      'root',
      help: 'The Flutter project.',
      defaultsTo: path.dirname(path.dirname(tool)),
    )
    ..addFlag(
      'check',
      negatable: false,
      help: 'Change nothing; fail when the code is out of date (for CI).',
    )
    ..addFlag(
      'prune',
      negatable: false,
      help: 'Delete generated files whose endpoint is gone.',
    )
    ..addFlag(
      'force',
      negatable: false,
      help: 'Replace generated sections that were edited by hand.',
    )
    ..addFlag('help', abbr: 'h', negatable: false);

  try {
    final options = parser.parse(args);
    if (options.flag('help')) {
      stdout.writeln(parser.usage);
      return;
    }
    exitCode = _run(options);
  } on FormatException catch (e) {
    stderr.writeln('${e.message}\n\n${parser.usage}');
    exitCode = 64;
  } on GeneratorException catch (e) {
    stderr.writeln('Nothing was changed.\n$e');
    exitCode = 1;
  }
}

int _run(ArgResults options) {
  final root = path.normalize(path.absolute(options.option('root')!));
  final check = options.flag('check');
  final prune = options.flag('prune');
  final plan = createPlan(
    projectRoot: root,
    config: Config.load(options.option('config')!, projectRoot: root),
    force: options.flag('force'),
  );

  void list(IOSink sink, String title, Iterable<String> files) {
    if (files.isEmpty) return;
    sink.writeln('\n$title');
    for (final file in files) {
      sink.writeln('  ${file.replaceFirst('$root${path.separator}', '')}');
    }
  }

  if (plan.conflicts.isNotEmpty) {
    list(stderr, 'Nothing was changed. Fix these first:', plan.conflicts);
    return 1;
  }
  if (!check) applyPlan(plan, prune: prune);

  final updated = plan.writes.length - plan.created.length;
  stdout.writeln(
    'Features: ${plan.features.length}. Files: ${plan.created.length} '
    '${check ? 'missing' : 'created'}, $updated '
    '${check ? 'out of date' : 'updated'}, ${plan.unchanged} unchanged.',
  );
  if (check) list(stdout, 'Out of date:', plan.writes.keys);
  list(
    stdout,
    prune && !check
        ? 'Deleted, their endpoint is gone:'
        : 'Their endpoint is gone; delete them with --prune:',
    plan.stale,
  );
  list(
    stdout,
    'Their endpoint is gone, but they have handwritten code. Clean up by hand:',
    plan.staleWithCode,
  );
  if (plan.withoutChecksum.isNotEmpty) {
    stdout.writeln(
      '\n${plan.withoutChecksum.length} files came from generator 1.x, which '
      'could not notice manual edits. Review the git diff once.',
    );
  }
  return check && !plan.isUpToDate ? 1 : 0;
}
