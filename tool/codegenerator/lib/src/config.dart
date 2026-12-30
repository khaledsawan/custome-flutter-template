import 'dart:io';

import 'package:feature_generator/src/models.dart';
import 'package:path/path.dart' as path;
import 'package:yaml/yaml.dart';

enum WriteMode { modify, overwrite }

enum ParamsStyle { named, positional }

class CacheRule {
  CacheRule({required this.type, this.ttlMinutes, this.forceRefresh = false});

  /// A value of the app's `CacheType`.
  final String type;
  final int? ttlMinutes;
  final bool forceRefresh;
}

/// Settings from `config.yaml`. Unknown keys and wrong values throw, so a typo
/// never silently falls back to the defaults.
class Config {
  Config({
    required this.packageName,
    this.include = const {},
    this.exclude = const {},
    this.sources = true,
    this.implements = true,
    this.repositories = true,
    this.useCases = true,
    this.mode = WriteMode.modify,
    this.paramsStyle = ParamsStyle.named,
    this.cache = const {},
  });

  final String packageName;
  final Set<String> include;
  final Set<String> exclude;
  final bool sources;
  final bool implements;
  final bool repositories;
  final bool useCases;
  final WriteMode mode;
  final ParamsStyle paramsStyle;

  /// Client method name to its cache rule.
  final Map<String, CacheRule> cache;

  bool generates(String feature) =>
      include.isEmpty ? !exclude.contains(feature) : include.contains(feature);

  /// Loads [configPath]; the package name comes from the app's pubspec.
  static Config load(String configPath, {required String projectRoot}) {
    final file = File(configPath);
    if (!file.existsSync()) {
      throw GeneratorException('Config file not found: $configPath');
    }
    final pubspec = File(path.join(projectRoot, 'pubspec.yaml'));
    if (!pubspec.existsSync()) {
      throw GeneratorException('No pubspec.yaml in $projectRoot');
    }
    final name = (loadYaml(pubspec.readAsStringSync()) as Map)['name'];
    return Config.parse(file.readAsStringSync(), packageName: '$name');
  }

  factory Config.parse(String yaml, {required String packageName}) {
    final Object? document;
    try {
      document = loadYaml(yaml);
    } on YamlException catch (e) {
      throw GeneratorException('config.yaml is not valid YAML: ${e.message}');
    }

    final root = _map(document, 'config.yaml', const {
      'package_name',
      'features',
      'folders',
      'file_mode',
      'params_style',
      'cache',
    });
    final configured = root['package_name'];
    if (configured != null && configured != packageName) {
      throw GeneratorException(
        'package_name is "$configured" but pubspec.yaml says "$packageName". '
        'Remove package_name from config.yaml.',
      );
    }

    final features = _map(root['features'], 'features', const {
      'include',
      'exclude',
    });
    final folders = _map(root['folders'], 'folders', const {'data', 'domain'});
    final data = _map(folders['data'], 'folders.data', const {
      'sources',
      'implements',
    });
    final domain = _map(folders['domain'], 'folders.domain', const {
      'repositories',
      'usecases',
    });

    return Config(
      packageName: packageName,
      include: _names(features['include'], 'features.include'),
      exclude: _names(features['exclude'], 'features.exclude'),
      sources: _bool(data['sources'], 'folders.data.sources', true),
      implements: _bool(data['implements'], 'folders.data.implements', true),
      repositories: _bool(
        domain['repositories'],
        'folders.domain.repositories',
        true,
      ),
      useCases: _bool(domain['usecases'], 'folders.domain.usecases', true),
      mode: _choice(root['file_mode'], 'file_mode', WriteMode.values),
      paramsStyle: _choice(
        root['params_style'],
        'params_style',
        ParamsStyle.values,
      ),
      cache: {
        for (final MapEntry(:key, :value) in _map(
          root['cache'],
          'cache',
          null,
        ).entries)
          '$key': _cacheRule(value, 'cache.$key'),
      },
    );
  }
}

CacheRule _cacheRule(Object? value, String key) {
  final rule = _map(value, key, const {'type', 'ttl_minutes', 'force_refresh'});
  final type = rule['type'];
  if (!const {'memory', 'persistent', 'secure'}.contains(type)) {
    throw GeneratorException(
      '$key.type must be memory, persistent or secure, not "$type".',
    );
  }
  final ttl = rule['ttl_minutes'];
  if (ttl != null && (ttl is! int || ttl <= 0)) {
    throw GeneratorException(
      '$key.ttl_minutes must be a whole number above 0.',
    );
  }
  return CacheRule(
    type: type as String,
    ttlMinutes: ttl as int?,
    forceRefresh: _bool(rule['force_refresh'], '$key.force_refresh', false),
  );
}

Map<Object?, Object?> _map(Object? value, String key, Set<String>? allowed) {
  if (value == null) return const {};
  if (value is! Map) {
    throw GeneratorException('$key must be a list of settings.');
  }
  final unknown = value.keys.where((k) => !(allowed?.contains(k) ?? true));
  if (unknown.isNotEmpty) {
    throw GeneratorException(
      'Unknown setting in $key: ${unknown.join(', ')}. '
      'Allowed: ${allowed!.join(', ')}.',
    );
  }
  return value;
}

Set<String> _names(Object? value, String key) {
  if (value == null) return const {};
  if (value is! List) throw GeneratorException('$key must be a list.');
  return {for (final name in value) '$name'};
}

bool _bool(Object? value, String key, bool fallback) => switch (value) {
  null => fallback,
  final bool value => value,
  _ => throw GeneratorException('$key must be true or false, not "$value".'),
};

T _choice<T extends Enum>(Object? value, String key, List<T> values) {
  if (value == null) return values.first;
  for (final option in values) {
    if (option.name == value) return option;
  }
  throw GeneratorException(
    '$key must be ${values.map((v) => v.name).join(' or ')}, not "$value".',
  );
}
