import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:feature_generator/src/config.dart';
import 'package:feature_generator/src/models.dart';

/// One file to generate. [path] is relative to the feature folder.
class GeneratedFile {
  GeneratedFile({
    required this.path,
    required this.type,
    required this.body,
    this.imports = const {},
  });

  final String path;

  /// Name in the file's markers.
  final String type;
  final String body;

  /// Import URIs.
  final Set<String> imports;
}

const _dartz = 'package:dartz/dartz.dart';
const _injectable = 'package:injectable/injectable.dart';
const _openApi = 'package:openapi/openapi.dart';

/// Where types outside the OpenAPI client come from; null needs no import.
const _typeImports = <String, String?>{
  'String': null,
  'int': null,
  'double': null,
  'num': null,
  'bool': null,
  'void': null,
  'dynamic': null,
  'Object': null,
  'DateTime': null,
  'List': null,
  'Map': null,
  'Set': null,
  'Uint8List': 'dart:typed_data',
  'BuiltList': 'package:built_collection/built_collection.dart',
  'BuiltMap': 'package:built_collection/built_collection.dart',
  'BuiltSet': 'package:built_collection/built_collection.dart',
  'JsonObject': 'package:built_value/json_object.dart',
  'MultipartFile': 'package:dio/dio.dart',
};

/// Imports needed to write [types].
Set<String> importsFor(Iterable<String> types) {
  final names = _TypeNames();
  for (final type in types) {
    // `void` can't be a variable's type, but it can be a return type.
    parseString(content: '$type f() => throw 0;').unit.accept(names);
  }
  return {
    for (final name in names.found)
      if (!_typeImports.containsKey(name))
        _openApi
      else if (_typeImports[name] != null)
        _typeImports[name]!,
  };
}

class _TypeNames extends RecursiveAstVisitor<void> {
  final found = <String>{};

  @override
  void visitNamedType(NamedType node) {
    found.add(node.name.lexeme);
    super.visitNamedType(node);
  }
}

List<GeneratedFile> featureFiles(ApiInfo api, Config config) => [
  if (config.sources) _remoteDataSource(api),
  if (config.repositories) _repository(api, config),
  if (config.implements) _repositoryImplementation(api, config),
  if (config.useCases)
    for (final method in api.methods) ...[
      if (method.parameters.isNotEmpty) _params(method, config),
      _useCase(api, method, config),
    ],
];

String _core(Config config, String file) =>
    'package:${config.packageName}/core/$file';

String _feature(Config config, ApiInfo api, String file) =>
    'package:${config.packageName}/features/${api.featureName}/$file';

GeneratedFile _remoteDataSource(ApiInfo api) => GeneratedFile(
  path: 'data/sources/${api.featureName}_remote_data_source.dart',
  type: 'remote_data_source',
  imports: {_injectable, _openApi},
  body:
      '''
@singleton
class ${api.pascalName}RemoteDataSource extends ${api.className} {
  ${api.pascalName}RemoteDataSource(super.dio, super.serializers);
}''',
);

String _signature(MethodInfo method) {
  final params = method.parameters.isEmpty
      ? ''
      : '{required ${method.paramsClass} params}';
  return 'Future<Either<dynamic, ${method.resultType}>> ${method.name}($params)';
}

GeneratedFile _repository(ApiInfo api, Config config) => GeneratedFile(
  path: 'domain/repositories/${api.featureName}_repository.dart',
  type: 'repository_interface',
  imports: {
    _dartz,
    if (api.methods.any((m) => m.parameters.isNotEmpty))
      _feature(config, api, 'domain/usecases/params.dart'),
    ...importsFor(api.methods.map((m) => m.resultType)),
  },
  body:
      '''
abstract class ${api.pascalName}Repository {
${api.methods.map((m) => '${_signature(m)};').join('\n\n')}
}''',
);

GeneratedFile _repositoryImplementation(ApiInfo api, Config config) {
  final rules = [for (final m in api.methods) ?config.cache[m.name]];
  return GeneratedFile(
    path: 'data/implements/${api.featureName}_repository_imp.dart',
    type: 'repository_implementation',
    imports: {
      _dartz,
      _injectable,
      _core(config, 'base/base_repo.dart'),
      _core(config, 'model/fetch_data_params.dart'),
      _feature(
        config,
        api,
        'data/sources/${api.featureName}_remote_data_source.dart',
      ),
      _feature(
        config,
        api,
        'domain/repositories/${api.featureName}_repository.dart',
      ),
      if (api.methods.any((m) => m.parameters.isNotEmpty))
        _feature(config, api, 'domain/usecases/params.dart'),
      if (api.methods.any((m) => m.parameters.isEmpty))
        _core(config, 'usecases/usecase.dart'),
      if (rules.isNotEmpty) ...{
        _core(config, 'cache/cache_key_generator.dart'),
        _core(config, 'cache/cache_type.dart'),
      },
      ...importsFor(api.methods.map((m) => m.resultType)),
    },
    body:
        '''
@LazySingleton(as: ${api.pascalName}Repository)
class ${api.pascalName}RepositoryImp extends BaseRepository
    implements ${api.pascalName}Repository {
  final ${api.pascalName}RemoteDataSource remoteDataSource;

  ${api.pascalName}RepositoryImp({
    required this.remoteDataSource,
    required super.networkInfo,
    super.cacheManager,
  });

${api.methods.map((m) => _fetchMethod(api, m, config.cache[m.name])).join('\n\n')}
}''',
  );
}

String _fetchMethod(ApiInfo api, MethodInfo method, CacheRule? cache) {
  final hasParams = method.parameters.isNotEmpty;
  final arguments = method.parameters
      .map((p) => '${p.name}: p.${p.name},')
      .join();
  final call = 'await remoteDataSource.${method.name}($arguments)';
  final params = hasParams ? 'params' : 'const NoParams()';
  final caching = [
    if (cache != null) ...[
      'cacheType: CacheType.${cache.type},',
      "cacheKey: CacheKeyGenerator.generateKey('${api.featureName}.${method.name}', $params),",
      if (cache.ttlMinutes != null)
        'ttl: const Duration(minutes: ${cache.ttlMinutes}),',
      if (cache.forceRefresh) 'forceRefresh: true,',
    ],
  ].join('\n');

  return '''
  @override
  ${_signature(method)} async {
    return fetchData<${method.resultType}, ${method.paramsClass}>(
      params: FetchDataParams(
        getData: (p) async {
          ${method.isVoid ? '$call;' : 'final response = $call;\nreturn response.data;'}
        },
        requestParams: $params,
        $caching
      ),
    );
  }''';
}

GeneratedFile _params(MethodInfo method, Config config) {
  final named = config.paramsStyle == ParamsStyle.named;
  final arguments = method.parameters
      .map((p) {
        if (!named) return 'this.${p.name},';
        if (p.isRequired) return 'required this.${p.name},';
        final value = p.defaultValue == null ? '' : ' = ${p.defaultValue}';
        return 'this.${p.name}$value,';
      })
      .join('\n');

  return GeneratedFile(
    path: 'domain/usecases/${method.useCaseFolder}/${method.paramsFile}',
    type: 'params_${method.useCaseFolder}',
    imports: {
      _core(config, 'model/i_params.dart'),
      ...importsFor(method.parameters.map((p) => p.type)),
    },
    body:
        '''
class ${method.paramsClass} extends Params {
  const ${method.paramsClass}(${named ? '{$arguments}' : arguments});

${method.parameters.map((p) => 'final ${p.type} ${p.name};').join('\n')}

  @override
  List<Object?> get props => [${method.parameters.map((p) => p.name).join(', ')}];
}''',
  );
}

GeneratedFile _useCase(ApiInfo api, MethodInfo method, Config config) {
  final hasParams = method.parameters.isNotEmpty;
  return GeneratedFile(
    path: 'domain/usecases/${method.useCaseFolder}/${method.useCaseFile}',
    type: 'use_case_${method.useCaseFolder}',
    imports: {
      _dartz,
      _injectable,
      _core(config, 'usecases/usecase.dart'),
      _feature(
        config,
        api,
        'domain/repositories/${api.featureName}_repository.dart',
      ),
      if (hasParams)
        _feature(
          config,
          api,
          'domain/usecases/${method.useCaseFolder}/${method.paramsFile}',
        ),
      ...importsFor([method.resultType]),
    },
    body:
        '''
@injectable
class ${method.useCaseClass} extends UseCase<${method.resultType}, ${method.paramsClass}> {
  final ${api.pascalName}Repository repository;

  ${method.useCaseClass}(this.repository);

  @override
  Future<Either<dynamic, ${method.resultType}>> call(${method.paramsClass} params) =>
      repository.${method.name}(${hasParams ? 'params: params' : ''});
}''',
  );
}
