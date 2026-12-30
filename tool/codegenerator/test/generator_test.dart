import 'dart:io';

import 'package:feature_generator/feature_generator.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

const _dio = '''
    CancelToken? cancelToken,
    Map<String, dynamic>? headers,
    Map<String, dynamic>? extra,
    ValidateStatus? validateStatus,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
''';

String _method(String name, String type, [String parameters = '']) =>
    '''
  /// Docs with a brace { and Future<Response<Wrong>> wrong({ in them.
  Future<Response<$type>> $name({ $parameters $_dio }) async {
    final text = '}';
    throw text;
  }
''';

String _api(String name, List<String> methods) =>
    'class ${name}Api {\n'
    '  final Dio _dio;\n  const ${name}Api(this._dio);\n'
    '${methods.join('\n')}\n}';

void main() {
  late Directory root;

  File file(String name) => File(path.join(root.path, name));
  void write(String name, String content) => file(name)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(content);
  String read(String name) => file(name).readAsStringSync();

  Config config([String yaml = '']) => Config.parse(yaml, packageName: 'app');
  Plan plan({String yaml = '', bool force = false}) =>
      createPlan(projectRoot: root.path, config: config(yaml), force: force);
  void generate({String yaml = '', bool prune = false}) {
    final result = plan(yaml: yaml);
    expect(result.conflicts, isEmpty);
    applyPlan(result, prune: prune);
  }

  Matcher fails(String text) => throwsA(
    isA<GeneratorException>().having(
      (e) => e.message,
      'message',
      contains(text),
    ),
  );

  const useCases = 'lib/features/pet/domain/usecases';
  const showParams = '$useCases/show_pet_use_case/show_pet_params.dart';
  const showUseCase = '$useCases/show_pet_use_case/show_pet_use_case.dart';
  const implementation =
      'lib/features/pet/data/implements/pet_repository_imp.dart';

  final list = _method('listPets', 'BuiltList<Pet>');
  final show = _method('showPet', 'Pet', 'required int petId, String? lang,');

  setUp(() {
    root = Directory.systemTemp.createTempSync('feature_generator');
    write('lib/core/model/i_params.dart', 'List<Object?> get props => [];');
    write('openapi/lib/src/api/pet_api.dart', _api('Pet', [list, show]));
  });
  tearDown(() => root.deleteSync(recursive: true));

  group('reading the client', () {
    MethodInfo method(String type, [String parameters = '']) => parseApiFile(
      _api('StoreOrders', [_method('go', type, parameters)]),
      'x_api.dart',
    ).methods.single;

    test('names the feature after the class', () {
      final api = parseApiFile(_api('StoreOrders', [show]), 'x_api.dart');
      expect(api.featureName, 'store_orders');
      expect(api.pascalName, 'StoreOrders');
    });

    test('reads nested types, defaults, functions and annotations', () {
      final parameters = method(
        'BuiltMap<String, BuiltList<Pet>>',
        "@Deprecated('old, unused') required BuiltMap<String, int> counts, "
            "String? sort = 'a, b', num? price, MultipartFile? file,",
      ).parameters;
      expect(parameters.map((p) => '${p.type} ${p.name}'), [
        'BuiltMap<String, int> counts',
        'String? sort',
        'num? price',
        'MultipartFile? file',
      ]);
      expect(parameters.first.isRequired, isTrue);
      expect(parameters[1].defaultValue, "'a, b'");
    });

    test('makes the result nullable except void', () {
      expect(method('Pet').resultType, 'Pet?');
      expect(method('void').resultType, 'void');
      expect(method('BuiltList<Pet?>').resultType, 'BuiltList<Pet?>?');
    });

    test('stops on anything it does not understand', () {
      expect(() => parseApiFile('class PetApi {', 'x'), fails('valid Dart'));
      expect(() => parseApiFile('class Pet {}', 'x'), fails('"Api"'));
      expect(() => parseApiFile('class PetApi {}', 'x'), fails('no endpoints'));
      expect(
        () => parseApiFile('class PetApi { Future<int> a() => b; }', 'x'),
        fails('PetApi.a returns "Future<int>"'),
      );
    });

    test('finds the import of every type', () {
      expect(importsFor(['void', 'int?', 'num', 'BuiltList<String>']), {
        'package:built_collection/built_collection.dart',
      });
      expect(importsFor(['MultipartFile?', 'Uint8List', 'JsonObject?']), {
        'package:dio/dio.dart',
        'dart:typed_data',
        'package:built_value/json_object.dart',
      });
      expect(importsFor(['BuiltMap<String, BuiltList<Pet>>']), {
        'package:built_collection/built_collection.dart',
        'package:openapi/openapi.dart',
      });
    });
  });

  group('config', () {
    test('stops on typos instead of using defaults', () {
      expect(() => config('file_mode modify\nfolders: 1'), fails('YAML'));
      expect(() => config('filemode: modify'), fails('filemode'));
      expect(() => config('file_mode: modfy'), fails('modfy'));
      expect(() => config('folders: {data: {sources: yes}}'), fails('yes'));
      expect(() => config('cache: {a: {type: disk}}'), fails('disk'));
      expect(() => config('package_name: other'), fails('pubspec.yaml'));
      expect(
        () => Config.load('missing.yaml', projectRoot: root.path),
        fails('not found'),
      );
    });

    test('stops on features and endpoints that do not exist', () {
      expect(() => plan(yaml: 'features: {include: [pets]}'), fails('pets'));
      expect(
        () => plan(yaml: 'cache: {showPets: {type: memory}}'),
        fails('showPets'),
      );
    });

    test('an empty file means defaults', () {
      expect(config().paramsStyle, ParamsStyle.named);
      expect(config().mode, WriteMode.modify);
    });
  });

  group('generated code', () {
    test('named params keep required and optional apart', () {
      generate();
      expect(
        normalize(read(showParams)),
        contains(
          normalize(
            'const ShowPetParams({required this.petId, this.lang});'
            'final int petId; final String? lang;'
            '@override List<Object?> get props => [petId, lang];',
          ),
        ),
      );
    });

    test('positional params are still possible', () {
      generate(yaml: 'params_style: positional');
      expect(
        read(showParams),
        contains('ShowPetParams(this.petId, this.lang)'),
      );
    });

    test('caching from the config gets a key per endpoint', () {
      generate(
        yaml:
            'cache: {showPet: {type: secure, ttl_minutes: 5, '
            'force_refresh: true}}',
      );
      expect(
        normalize(read(implementation)),
        contains(
          normalize(
            'requestParams: params, cacheType: CacheType.secure, '
            "cacheKey: CacheKeyGenerator.generateKey('pet.showPet', params), "
            'ttl: const Duration(minutes: 5), forceRefresh: true,',
          ),
        ),
      );
    });

    test('two endpoints with one file name stop the run', () {
      write(
        'openapi/lib/src/api/pet_api.dart',
        _api('Pet', [show, _method('ShowPet', 'Pet')]),
      );
      expect(plan, fails('operationIds'));
    });

    test('needs props in the core Params class', () {
      write('lib/core/model/i_params.dart', 'abstract class Params {}');
      expect(plan, fails('get props'));
    });
  });

  group('running again', () {
    test('changes nothing, also after dart format', () {
      generate();
      expect(plan().isUpToDate, isTrue);
      write(
        showUseCase,
        read(showUseCase).replaceAll('{\n', '{\n\n').replaceAll('\n', '\r\n'),
      );
      expect(plan().isUpToDate, isTrue);
    });

    test('keeps handwritten code and its imports', () {
      generate();
      write(showUseCase, '''
// Licence.

import 'package:a/a.dart'
    show A, B;
import 'package:b/b.dart' as b;
${read(showUseCase)}
extension Mine on ShowPetUseCase { A get a => b.a; }
''');
      write(
        'openapi/lib/src/api/pet_api.dart',
        _api('Pet', [list, _method('showPet', 'JsonObject', 'String? id,')]),
      );
      generate();
      final result = read(showUseCase);
      expect(result, startsWith('// Licence.'));
      expect(result, contains("import 'package:a/a.dart' show A, B;"));
      expect(result, contains("import 'package:b/b.dart' as b;"));
      expect(
        result,
        contains("import 'package:built_value/json_object.dart';"),
      );
      expect(result, contains('extension Mine on ShowPetUseCase'));
      expect('class ShowPetUseCase'.allMatches(result), hasLength(1));
      expect(plan().isUpToDate, isTrue);
    });

    test('drops imports that are no longer needed', () {
      generate();
      expect(read(showUseCase), contains('package:openapi/openapi.dart'));
      write(
        'openapi/lib/src/api/pet_api.dart',
        _api('Pet', [list, _method('showPet', 'void', 'int? petId,')]),
      );
      generate();
      expect(read(showUseCase), isNot(contains('package:openapi')));
    });

    test('an edit inside the section stops everything', () {
      generate();
      write(
        implementation,
        read(implementation).replaceFirst('p.lang', "'ar'"),
      );
      write('openapi/lib/src/api/pet_api.dart', _api('Pet', [show]));
      final result = plan();
      expect(result.conflicts.single, contains('edited inside'));
      expect(() => applyPlan(result), throwsStateError);
      expect(read(implementation), contains("'ar'"));
      expect(plan(force: true).conflicts, isEmpty);
    });

    test('a handwritten or damaged file is never touched', () {
      write(showUseCase, 'class ShowPetUseCase {}');
      expect(plan().conflicts.single, contains('was not made by'));
      file(showUseCase).deleteSync();
      generate();
      write(
        showUseCase,
        read(showUseCase).replaceFirst('// GENERATED END', '// END'),
      );
      expect(plan(force: true).conflicts.single, contains('damaged'));
    });

    test('files of generator 1.x are taken over', () {
      write(showUseCase, '''
// ignore: unused_import
import 'package:dartz/dartz.dart';
import 'package:old/old.dart';

// GENERATED START - pet - use_case_show_pet_use_case
// This section is auto-generated. Do not edit manually.

class Old {}

// GENERATED END - pet - use_case_show_pet_use_case''');
      expect(plan().withoutChecksum, hasLength(1));
      generate();
      expect(read(showUseCase), isNot(contains('Old')));
      expect(read(showUseCase), isNot(contains('package:old')));
      expect(read(showUseCase), isNot(contains('unused_import')));
      expect(plan().withoutChecksum, isEmpty);
    });
  });

  group('a removed endpoint', () {
    setUp(() {
      generate();
      write('$useCases/browse/find_use_case.dart', 'class FindUseCase {}');
      write('openapi/lib/src/api/pet_api.dart', _api('Pet', [list]));
    });

    test('is reported, and only deleted when asked', () {
      generate();
      expect(plan().isUpToDate, isFalse);
      expect(file(showUseCase).existsSync(), isTrue);
      expect(read('$useCases/use_cases.dart'), isNot(contains('show_pet')));
      expect(read('$useCases/use_cases.dart'), contains('browse/find_use'));

      generate(prune: true);
      expect(file(showUseCase).parent.existsSync(), isFalse);
      expect(file('$useCases/params.dart').existsSync(), isFalse);
      expect(file('$useCases/browse/find_use_case.dart').existsSync(), isTrue);
      expect(plan().isUpToDate, isTrue);
    });

    test('is not deleted when the file has handwritten code', () {
      write(showUseCase, '${read(showUseCase)}\nclass Mine {}\n');
      generate(prune: true);
      expect(read(showUseCase), contains('class Mine'));
      expect(plan().staleWithCode, hasLength(1));
    });

    test('covers whole features, but not ones switched off', () {
      write('openapi/lib/src/api/shop_api.dart', _api('Shop', [list]));
      generate();
      file('openapi/lib/src/api/shop_api.dart').deleteSync();
      expect(
        plan().stale.where((f) => f.contains('features/shop')),
        hasLength(5),
      );
      applyPlan(plan(), prune: true);
      expect(
        Directory(path.join(root.path, 'lib/features/shop')).existsSync(),
        isFalse,
      );

      write('openapi/lib/src/api/shop_api.dart', _api('Shop', [list]));
      generate();
      expect(
        plan(
          yaml: 'features: {exclude: [shop]}',
        ).stale.where((f) => f.contains('features/shop')),
        isEmpty,
      );
    });
  });
}
