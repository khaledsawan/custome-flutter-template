import 'dart:io';

import 'package:feature_generator/src/api_parser.dart';
import 'package:feature_generator/src/config.dart';
import 'package:feature_generator/src/managed_file.dart';
import 'package:feature_generator/src/models.dart';
import 'package:feature_generator/src/templates.dart';
import 'package:path/path.dart' as path;

/// What a run will do. Making a plan changes nothing on disk.
class Plan {
  /// File path to its new content.
  final Map<String, String> writes = {};
  final Set<String> created = {};
  final List<String> features = [];
  int unchanged = 0;

  /// Every file the generator owns now, changed or not.
  final Set<String> targets = {};

  /// Generated files whose endpoint is gone and that hold nothing else.
  final List<String> stale = [];

  /// Stale too, but with handwritten code: a person has to look.
  final List<String> staleWithCode = [];

  /// Files of generator 1.x, where a manual edit can't be noticed.
  final List<String> withoutChecksum = [];

  /// Problems that stop the run.
  final List<String> conflicts = [];

  bool get isUpToDate =>
      writes.isEmpty && stale.isEmpty && staleWithCode.isEmpty;
}

final _marker = RegExp(
  r'^// GENERATED START - (\w+) - ((?:params|use_case)_\w+|use_cases_barrel|'
  r'remote_data_source|repository_interface|repository_implementation)\r?$',
  multiLine: true,
);

Plan createPlan({
  required String projectRoot,
  required Config config,
  bool force = false,
}) {
  final apis = _readApis(path.join(projectRoot, 'openapi/lib/src/api'));
  _checkNames(apis, config);
  if (config.useCases) _checkParams(projectRoot);

  final plan = Plan();
  final featuresDir = path.join(projectRoot, 'lib/features');
  for (final api in apis.where((a) => config.generates(a.featureName))) {
    plan.features.add(api.featureName);
    _planFeature(plan, api, config, featuresDir, force);
  }
  _findStale(plan, config, featuresDir);
  return plan;
}

/// Writes the plan; [prune] also deletes [Plan.stale].
void applyPlan(Plan plan, {bool prune = false}) {
  if (plan.conflicts.isNotEmpty) {
    throw StateError('A plan with conflicts cannot be applied.');
  }
  plan.writes.forEach((file, content) {
    File(file)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
  });
  if (!prune) return;
  for (final file in plan.stale) {
    File(file).deleteSync();
    // Stops at the first folder that still holds something.
    var folder = File(file).parent;
    while (path.basename(folder.path) != 'features' &&
        folder.listSync().isEmpty) {
      folder.deleteSync();
      folder = folder.parent;
    }
  }
}

List<ApiInfo> _readApis(String apiDir) {
  final directory = Directory(apiDir);
  final files = !directory.existsSync()
      ? const <File>[]
      : (directory
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('_api.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path)));
  if (files.isEmpty) {
    throw GeneratorException(
      'No API classes in $apiDir. Generate the OpenAPI client first.',
    );
  }
  return [for (final f in files) parseApiFile(f.readAsStringSync(), f.path)];
}

/// A name in the config that matches nothing is a typo.
void _checkNames(List<ApiInfo> apis, Config config) {
  final features = {for (final a in apis) a.featureName};
  final methods = {for (final a in apis) ...a.methods.map((m) => m.name)};
  final unknown = [
    ...{...config.include, ...config.exclude}.difference(features),
    ...config.cache.keys.toSet().difference(methods),
  ];
  if (unknown.isNotEmpty) {
    throw GeneratorException(
      'config.yaml names features or endpoints that do not exist: '
      '${unknown.join(', ')}.\nFeatures: ${features.join(', ')}.',
    );
  }
}

/// Generated params override `props`, which cache keys are made of.
void _checkParams(String projectRoot) {
  final file = File(path.join(projectRoot, 'lib/core/model/i_params.dart'));
  if (!file.existsSync() || !file.readAsStringSync().contains('get props')) {
    throw GeneratorException(
      'lib/core/model/i_params.dart needs this in its Params class:\n'
      '  List<Object?> get props => const [];',
    );
  }
}

void _planFeature(
  Plan plan,
  ApiInfo api,
  Config config,
  String featuresDir,
  bool force,
) {
  final featureDir = path.join(featuresDir, api.featureName);
  final files = featureFiles(api, config);
  final targets = <String>{};
  for (final file in files) {
    if (!targets.add(file.path)) {
      throw GeneratorException(
        'Two endpoints of ${api.className} would both write ${file.path}. '
        'Give them different operationIds.',
      );
    }
  }
  if (config.useCases) files.addAll(_barrels(featureDir, targets));

  for (final file in files) {
    final target = File(path.join(featureDir, file.path));
    try {
      _planFile(plan, api, config, file, target, force);
    } on GeneratorException catch (e) {
      plan.conflicts.add('${target.path}: ${e.message}');
    }
  }
}

void _planFile(
  Plan plan,
  ApiInfo api,
  Config config,
  GeneratedFile file,
  File target,
  bool force,
) {
  plan.targets.add(target.path);
  final modify = config.mode == WriteMode.modify;
  final before = target.existsSync() ? target.readAsStringSync() : null;
  ManagedFile? existing;
  if (before != null && modify && before.trim().isNotEmpty) {
    existing = ManagedFile.parse(before, api.featureName, file.type);
    if (existing == null) {
      throw GeneratorException(
        'was not made by the generator; move or rename it',
      );
    }
    if (existing.wasEdited && !force) {
      throw GeneratorException(
        'was edited inside the generated section; move the edit outside the '
        'markers (caching goes in config.yaml), or use --force to drop it',
      );
    }
    if (existing.checksum == null) plan.withoutChecksum.add(target.path);
  }

  final after = render(
    feature: api.featureName,
    type: file.type,
    body: file.body,
    imports: file.imports,
    markers: modify,
    existing: existing,
  );
  if (before != null && normalize(before) == normalize(after)) {
    plan.unchanged++;
    return;
  }
  plan.writes[target.path] = after;
  if (before == null) plan.created.add(target.path);
}

/// `params.dart` and `use_cases.dart`: the generated files plus handwritten
/// ones with the same naming.
List<GeneratedFile> _barrels(String featureDir, Set<String> generated) {
  const folder = 'domain/usecases/';
  final paths = {...generated.where((p) => p.startsWith(folder))};
  final directory = Directory(path.join(featureDir, folder));
  if (directory.existsSync()) {
    for (final sub in directory.listSync().whereType<Directory>()) {
      for (final file in sub.listSync().whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        if (_marker.hasMatch(file.readAsStringSync())) continue;
        paths.add(
          path.posix.joinAll(
            path.split(path.relative(file.path, from: featureDir)),
          ),
        );
      }
    }
  }

  GeneratedFile? barrel(String name, String suffix) {
    final exports = [
      for (final p in paths)
        if (p.endsWith(suffix)) "export '${p.substring(folder.length)}';",
    ]..sort();
    if (exports.isEmpty) return null;
    return GeneratedFile(
      path: '$folder$name.dart',
      type: '${name}_barrel',
      body: exports.join('\n'),
    );
  }

  return [
    ?barrel('params', '_params.dart'),
    ?barrel('use_cases', '_use_case.dart'),
  ];
}

void _findStale(Plan plan, Config config, String featuresDir) {
  final directory = Directory(featuresDir);
  if (!directory.existsSync()) return;
  final files =
      directory
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  for (final file in files) {
    final content = file.readAsStringSync();
    final match = _marker.firstMatch(content);
    if (match == null) continue;
    final feature = match[1]!;
    final type = match[2]!;
    // Layers and features switched off in the config are left alone.
    if (!config.generates(feature) || !_layerIsOn(type, config)) continue;
    if (plan.targets.contains(file.path)) continue;

    var hasCode = true;
    try {
      final managed = ManagedFile.parse(content, feature, type)!;
      hasCode = managed.hasHandwrittenCode || managed.wasEdited;
    } on GeneratorException {
      // Damaged markers: a person has to look.
    }
    (hasCode ? plan.staleWithCode : plan.stale).add(file.path);
  }
}

bool _layerIsOn(String type, Config config) => switch (type) {
  'remote_data_source' => config.sources,
  'repository_interface' => config.repositories,
  'repository_implementation' => config.implements,
  _ => config.useCases,
};
