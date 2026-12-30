/// A problem the developer has to fix. Nothing is written when one is thrown.
class GeneratorException implements Exception {
  GeneratorException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ApiInfo {
  ApiInfo({
    required this.className,
    required this.featureName,
    required this.methods,
  });

  /// The class in the OpenAPI client, e.g. `StoreOrdersApi`.
  final String className;

  /// The feature folder, e.g. `store_orders`.
  final String featureName;
  final List<MethodInfo> methods;

  /// Prefix of the feature's classes, e.g. `StoreOrders`.
  String get pascalName => toPascalCase(featureName);
}

class MethodInfo {
  MethodInfo({
    required this.name,
    required this.dataType,
    required this.parameters,
  });

  final String name;

  /// `T` of the client's `Future<Response<T>>`.
  final String dataType;
  final List<ParameterInfo> parameters;

  bool get isVoid => dataType == 'void';

  /// `Response.data` is always nullable.
  String get resultType =>
      isVoid || dataType.endsWith('?') ? dataType : '$dataType?';

  String get paramsClass =>
      parameters.isEmpty ? 'NoParams' : '${toPascalCase(name)}Params';
  String get useCaseClass => '${toPascalCase(name)}UseCase';

  /// Folder and file name of the use case.
  String get useCaseFolder => toSnakeCase(useCaseClass);
  String get paramsFile => '${toSnakeCase(paramsClass)}.dart';
  String get useCaseFile => '$useCaseFolder.dart';
}

class ParameterInfo {
  ParameterInfo({
    required this.name,
    required this.type,
    required this.isRequired,
    this.defaultValue,
  });

  final String name;
  final String type;
  final bool isRequired;
  final String? defaultValue;
}

String toPascalCase(String name) => name
    .split('_')
    .where((word) => word.isNotEmpty)
    .map((word) => word[0].toUpperCase() + word.substring(1))
    .join();

String toSnakeCase(String name) => name.replaceAllMapped(
  RegExp('[A-Z]'),
  (match) => '${match.start == 0 ? '' : '_'}${match[0]!.toLowerCase()}',
);
