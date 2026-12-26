import 'package:flutter/foundation.dart';

enum ApiEnvironment { development, production }

class ApiConfiguration {
  final ApiEnvironment environment;
  final Uri baseUri;

  String get baseUrl => baseUri.toString();

  const ApiConfiguration._({required this.environment, required this.baseUri});

  factory ApiConfiguration.fromBuildConfig() {
    const environment = String.fromEnvironment('API_ENV');
    const baseUrl = String.fromEnvironment('API_BASE_URL');

    return ApiConfiguration.parse(
      environment: environment,
      baseUrl: baseUrl,
      isRelease: kReleaseMode,
    );
  }

  factory ApiConfiguration.parse({
    required String environment,
    required String baseUrl,
    bool isRelease = false,
  }) {
    final parsedEnvironment = switch (environment.trim().toLowerCase()) {
      'development' => ApiEnvironment.development,
      'production' => ApiEnvironment.production,
      _ => throw ArgumentError.value(
        environment,
        'environment',
        'Must be "development" or "production".',
      ),
    };

    if (isRelease && parsedEnvironment != ApiEnvironment.production) {
      throw ArgumentError.value(
        environment,
        'environment',
        'Release builds require API_ENV=production.',
      );
    }

    final configuredUrl = baseUrl.trim();
    if (configuredUrl.isEmpty) {
      throw ArgumentError.value(
        baseUrl,
        'baseUrl',
        'API_BASE_URL is required. Pass it with --dart-define=API_BASE_URL=... .',
      );
    }

    final uri = Uri.tryParse(configuredUrl);
    if (uri == null ||
        !uri.isAbsolute ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError.value(
        baseUrl,
        'baseUrl',
        'Must be an absolute HTTP(S) base URL without credentials, query, or fragment.',
      );
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw ArgumentError.value(
        baseUrl,
        'baseUrl',
        'API_BASE_URL must use HTTP or HTTPS.',
      );
    }

    if (parsedEnvironment == ApiEnvironment.production) {
      if (scheme != 'https') {
        throw ArgumentError.value(
          baseUrl,
          'baseUrl',
          'Production API_BASE_URL must use HTTPS.',
        );
      }
      if (_isLoopbackHost(uri.host)) {
        throw ArgumentError.value(
          baseUrl,
          'baseUrl',
          'Production API_BASE_URL cannot use a loopback host.',
        );
      }
    } else if (scheme == 'http' && !_isLocalDevelopmentHost(uri.host)) {
      throw ArgumentError.value(
        baseUrl,
        'baseUrl',
        'HTTP is allowed only for local development hosts; use HTTPS otherwise.',
      );
    }

    return ApiConfiguration._(environment: parsedEnvironment, baseUri: uri);
  }

  static bool _isLocalDevelopmentHost(String host) {
    final normalizedHost = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (normalizedHost == 'localhost' ||
        normalizedHost.endsWith('.localhost') ||
        normalizedHost == '::1' ||
        normalizedHost == '0:0:0:0:0:0:0:1') {
      return true;
    }

    final octets = normalizedHost.split('.');
    if (octets.length != 4) return false;

    final address = octets.map(int.tryParse).toList();
    if (address.any((octet) => octet == null || octet < 0 || octet > 255)) {
      return false;
    }

    final first = address[0]!;
    final second = address[1]!;
    return first == 10 ||
        first == 127 ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168) ||
        (first == 169 && second == 254);
  }

  static bool _isLoopbackHost(String host) {
    final normalizedHost = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (normalizedHost == 'localhost' ||
        normalizedHost.endsWith('.localhost') ||
        normalizedHost == '::1' ||
        normalizedHost == '0:0:0:0:0:0:0:1') {
      return true;
    }

    final octets = normalizedHost.split('.');
    if (octets.length != 4) return false;

    final address = octets.map(int.tryParse).toList();
    return address.every(
          (octet) => octet != null && octet >= 0 && octet <= 255,
        ) &&
        address.first == 127;
  }
}
