import 'package:customtemplate/core/cache/cache_key_generator.dart';
import 'package:customtemplate/core/model/i_params.dart';
import 'package:customtemplate/core/usecases/usecase.dart';
import 'package:flutter_test/flutter_test.dart';

class _Params extends Params {
  const _Params(this.id);

  final int id;

  @override
  List<Object?> get props => [id];
}

void main() {
  String key(String method, Params params) =>
      CacheKeyGenerator.generateKey(method, params);

  test('the same request has the same key', () {
    // ignore: prefer_const_constructors
    expect(key('pet.show', _Params(1)), key('pet.show', _Params(1)));
  });

  test('other values or endpoints have another key', () {
    expect(
      key('pet.show', const _Params(1)),
      isNot(key('pet.show', const _Params(2))),
    );
    expect(
      key('pet.index', const NoParams()),
      isNot(key('shop.index', const NoParams())),
    );
  });
}
