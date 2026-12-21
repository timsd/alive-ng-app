import 'dart:async';
import 'dart:convert';

import 'package:appwrite/appwrite.dart';
import 'package:appwrite/enums.dart' as appwrite_enums;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/appwrite_backend_config.dart';
import 'appwrite_client.dart';

/// Unified client for ALIVE Nigeria's always-on zero-sleep Node.js backend
/// (Payments, LiveKit Meet, Google Auth, Push Notifications, Email, Account).
///
/// Always prefers the always-on Coolify container when configured (0ms cold
/// start, warm HTTP keep-alive, cached JWT) and automatically falls back to
/// Appwrite Functions if the container is not configured or temporarily
/// unreachable.
class AlwaysOnApiClient {
  AlwaysOnApiClient._();
  static final AlwaysOnApiClient instance = AlwaysOnApiClient._();

  final Functions _functions = Functions(appwriteClient);
  final Account _account = Account(appwriteClient);

  String? _cachedJwt;
  DateTime? _jwtExpiresAt;
  DateTime? _lastWarmupAt;

  String get baseUrl =>
      AppwriteBackendConfig.alwaysOnApiUrl.trim().replaceAll(RegExp(r'/+$'), '');

  String get mediaBaseUrl =>
      AppwriteBackendConfig.mediaApiUrl.trim().replaceAll(RegExp(r'/+$'), '');

  bool get isConfigured => baseUrl.isNotEmpty;

  /// Clears cached JWT (e.g. on sign-out or account switch).
  void clearAuthCache() {
    _cachedJwt = null;
    _jwtExpiresAt = null;
  }

  Future<String?> _getJwt({bool forceRefresh = false}) async {
    final now = DateTime.now();
    if (!forceRefresh &&
        _cachedJwt != null &&
        _jwtExpiresAt != null &&
        now.isBefore(_jwtExpiresAt!)) {
      return _cachedJwt;
    }
    try {
      final token = await _account
          .createJWT()
          .timeout(const Duration(seconds: 4));
      final jwt = token.jwt.trim();
      if (jwt.isNotEmpty) {
        _cachedJwt = jwt;
        // Appwrite JWTs live 15 minutes; refresh proactively at 10 minutes.
        _jwtExpiresAt = now.add(const Duration(minutes: 10));
        return jwt;
      }
    } catch (_) {
      // Guest / unauthenticated call — proceed without JWT.
    }
    return null;
  }

  /// Lightweight non-blocking health ping to warm TLS & connection pool.
  void warmUp() {
    if (!isConfigured) return;
    final now = DateTime.now();
    if (_lastWarmupAt != null &&
        now.difference(_lastWarmupAt!) < const Duration(minutes: 4)) {
      return;
    }
    _lastWarmupAt = now;
    unawaited(
      http
          .get(Uri.parse('$baseUrl/health'))
          .timeout(const Duration(seconds: 4))
          .catchError((_) => http.Response('', 503)),
    );
  }

  /// Posts JSON to the always-on backend [path], falling back automatically to
  /// Appwrite Function [fallbackFunctionId] if unconfigured or unreachable.
  Future<AlwaysOnResponse> post({
    required String path,
    required String fallbackFunctionId,
    required Map<String, dynamic> body,
    bool includeAuth = true,
    bool asyncFallback = false,
    bool useMediaWorker = false,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final encodedBody = jsonEncode(body);
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final effectiveBase = useMediaWorker && mediaBaseUrl.isNotEmpty ? mediaBaseUrl : baseUrl;

    // 1. Primary: Always-on zero-sleep Coolify Node API
    if (effectiveBase.isNotEmpty) {
      try {
        final headers = <String, String>{
          'Content-Type': 'application/json',
          'X-Appwrite-Project': AppwriteBackendConfig.projectId,
        };
        if (includeAuth) {
          final jwt = await _getJwt();
          if (jwt != null && jwt.isNotEmpty) {
            headers['X-Appwrite-JWT'] = jwt;
          }
        }

        final uri = Uri.parse('$effectiveBase$normalizedPath');
        http.Response response = await http
            .post(uri, headers: headers, body: encodedBody)
            .timeout(timeout);

        // If cached JWT just expired, refresh once and retry immediately
        if (response.statusCode == 401 && includeAuth && _cachedJwt != null) {
          final freshJwt = await _getJwt(forceRefresh: true);
          if (freshJwt != null && freshJwt.isNotEmpty) {
            headers['X-Appwrite-JWT'] = freshJwt;
            response = await http
                .post(uri, headers: headers, body: encodedBody)
                .timeout(timeout);
          }
        }

        if (response.statusCode < 500 || fallbackFunctionId.trim().isEmpty) {
          return AlwaysOnResponse(
            statusCode: response.statusCode,
            rawBody: response.body,
            data: _tryDecodeMap(response.body),
            fromAlwaysOn: true,
          );
        }
        debugPrint(
          '[AlwaysOnApi] $normalizedPath returned ${response.statusCode}; falling back to Appwrite function $fallbackFunctionId',
        );
      } catch (e) {
        if (fallbackFunctionId.trim().isEmpty) {
          rethrow;
        }
        debugPrint(
          '[AlwaysOnApi] $normalizedPath unreachable ($e); falling back to Appwrite function $fallbackFunctionId',
        );
      }
    }

    // 2. Fallback: Appwrite Function execution
    final execution = await _functions
        .createExecution(
          functionId: fallbackFunctionId,
          body: encodedBody,
          xasync: asyncFallback,
          method: appwrite_enums.ExecutionMethod.pOST,
        )
        .timeout(timeout);

    return AlwaysOnResponse(
      statusCode: execution.responseStatusCode,
      rawBody: execution.responseBody,
      data: _tryDecodeMap(execution.responseBody),
      fromAlwaysOn: false,
    );
  }

  /// Performs an authenticated GET request against the always-on Coolify Node API.
  Future<AlwaysOnResponse> get({
    required String path,
    bool includeAuth = true,
    bool useMediaWorker = false,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final effectiveBase = useMediaWorker && mediaBaseUrl.isNotEmpty ? mediaBaseUrl : baseUrl;
    if (effectiveBase.isEmpty) {
      return const AlwaysOnResponse(
        statusCode: 503,
        rawBody: '',
        data: {'error': 'Always-on API is not configured.'},
        fromAlwaysOn: false,
      );
    }
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final headers = <String, String>{
      'Accept': 'application/json',
      'X-Appwrite-Project': AppwriteBackendConfig.projectId,
    };
    if (includeAuth) {
      final jwt = await _getJwt();
      if (jwt != null && jwt.isNotEmpty) {
        headers['X-Appwrite-JWT'] = jwt;
      }
    }
    final uri = Uri.parse('$effectiveBase$normalizedPath');
    http.Response response =
        await http.get(uri, headers: headers).timeout(timeout);
    if (response.statusCode == 401 && includeAuth && _cachedJwt != null) {
      final freshJwt = await _getJwt(forceRefresh: true);
      if (freshJwt != null && freshJwt.isNotEmpty) {
        headers['X-Appwrite-JWT'] = freshJwt;
        response = await http.get(uri, headers: headers).timeout(timeout);
      }
    }
    return AlwaysOnResponse(
      statusCode: response.statusCode,
      rawBody: response.body,
      data: _tryDecodeMap(response.body),
      fromAlwaysOn: true,
    );
  }

  /// Fire-and-forget variant for non-blocking background notifications/pushes.
  Future<void> postFireAndForget({
    required String path,
    required String fallbackFunctionId,
    required Map<String, dynamic> body,
    bool includeAuth = true,
  }) async {
    await post(
      path: path,
      fallbackFunctionId: fallbackFunctionId,
      body: body,
      includeAuth: includeAuth,
      asyncFallback: true,
      timeout: const Duration(seconds: 10),
    );
  }

  static Map<String, dynamic> _tryDecodeMap(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }
}

class AlwaysOnResponse {
  final int statusCode;
  final String rawBody;
  final Map<String, dynamic> data;
  final bool fromAlwaysOn;

  const AlwaysOnResponse({
    required this.statusCode,
    required this.rawBody,
    required this.data,
    required this.fromAlwaysOn,
  });

  bool get isOk => statusCode >= 200 && statusCode < 400 && data['error'] == null;
  String? get errorMessage => data['error']?.toString();
}
