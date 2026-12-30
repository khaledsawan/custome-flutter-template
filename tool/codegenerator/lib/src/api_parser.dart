import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:feature_generator/src/models.dart';
import 'package:path/path.dart' as path;

/// Parameters every client method has for Dio itself.
const _dioParameters = {
  'cancelToken',
  'headers',
  'extra',
  'validateStatus',
  'onSendProgress',
  'onReceiveProgress',
};

/// Reads an API class of the OpenAPI client with the Dart parser.
///
/// Anything unexpected throws: a skipped method would go missing in the app
/// without anyone noticing.
ApiInfo parseApiFile(String content, String filePath) {
  final fileName = path.basename(filePath);
  final parsed = parseString(content: content, throwIfDiagnostics: false);
  if (parsed.errors.isNotEmpty) {
    throw GeneratorException(
      '$fileName is not valid Dart: ${parsed.errors.first.message}',
    );
  }

  final classes = parsed.unit.declarations
      .whereType<ClassDeclaration>()
      .where((c) => _className(c).endsWith('Api'))
      .toList();
  if (classes.length != 1) {
    throw GeneratorException(
      '$fileName should have one class ending in "Api", found ${classes.length}.',
    );
  }

  final className = _className(classes.single);
  final methods = <MethodInfo>[];
  for (final method in _members(
    classes.single,
  ).whereType<MethodDeclaration>()) {
    if (method.isStatic || method.name.lexeme.startsWith('_')) continue;
    methods.add(_parseMethod(method, '$className.${method.name.lexeme}'));
  }
  if (methods.isEmpty) {
    throw GeneratorException('$className in $fileName has no endpoints.');
  }

  return ApiInfo(
    className: className,
    featureName: toSnakeCase(className.substring(0, className.length - 3)),
    methods: methods,
  );
}

String _className(ClassDeclaration c) => c.namePart.typeName.lexeme;

List<ClassMember> _members(ClassDeclaration c) => switch (c.body) {
  BlockClassBody(:final members) => members,
  _ => const [],
};

MethodInfo _parseMethod(MethodDeclaration method, String label) {
  final parameters = <ParameterInfo>[];
  for (final parameter
      in method.parameters?.parameters ?? const <FormalParameter>[]) {
    final name = parameter.name?.lexeme;
    if (_dioParameters.contains(name)) continue;
    final type = parameter.type?.toSource();
    if (name == null || type == null || !parameter.isNamed) {
      throw GeneratorException(
        '$label: cannot read the parameter "${parameter.toSource()}".',
      );
    }
    parameters.add(
      ParameterInfo(
        name: name,
        type: type,
        isRequired: parameter.isRequired,
        defaultValue: parameter.defaultClause?.value.toSource(),
      ),
    );
  }

  return MethodInfo(
    name: method.name.lexeme,
    dataType: _dataType(method.returnType, label),
    parameters: parameters,
  );
}

String _dataType(TypeAnnotation? type, String label) {
  if (type case NamedType(
    name: final future,
    :final typeArguments?,
  ) when future.lexeme == 'Future') {
    if (typeArguments.arguments.single case NamedType(
      name: final response,
      typeArguments: final inner?,
    ) when response.lexeme == 'Response') {
      return inner.arguments.single.toSource();
    }
  }
  throw GeneratorException(
    '$label returns "${type?.toSource()}", expected Future<Response<...>>.',
  );
}
