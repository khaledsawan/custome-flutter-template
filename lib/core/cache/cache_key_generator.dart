import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:customtemplate/core/model/i_params.dart';

/// Utility for generating cache keys from request parameters.
class CacheKeyGenerator {
  /// Generates a cache key from a method name and parameters.
  ///
  /// [methodName] - Name of the method/endpoint.
  /// [params] - Request parameters (must extend Params).
  ///
  /// Returns a unique cache key string.
  static String generateKey(String methodName, Params params) {
    final hash = sha256
        .convert(utf8.encode('$methodName:${params.props}'))
        .toString();
    return '${methodName}_$hash';
  }

  /// Generates a simple cache key from method name and custom identifier.
  ///
  /// [methodName] - Name of the method/endpoint.
  /// [identifier] - Custom identifier (e.g., user ID, resource ID).
  static String generateSimpleKey(String methodName, String identifier) {
    return '${methodName}_$identifier';
  }

  /// Generates a cache key with custom prefix.
  ///
  /// [prefix] - Prefix for the cache key (e.g., feature name).
  /// [methodName] - Name of the method/endpoint.
  /// [params] - Request parameters.
  static String generateKeyWithPrefix(
    String prefix,
    String methodName,
    Params params,
  ) {
    final key = generateKey(methodName, params);
    return '${prefix}_$key';
  }
}
