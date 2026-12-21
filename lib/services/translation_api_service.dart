import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'always_on_api_client.dart';

/// On-demand dynamic content translator (Layer 3 of Full-App Localization).
///
/// Calls `POST /api/translate` on ALIVE's always-on backend (`pay.alivenigeria.org`),
/// with a two-tier cache (in-memory + SharedPreferences) so repeated views of
/// Announcements, Events, Prayer Wall requests, Testimonies, and Chat messages
/// return instantaneously and work offline once translated.
class TranslationApiService {
  TranslationApiService._();
  static final TranslationApiService instance = TranslationApiService._();

  static const String _prefsKey = 'alive_dynamic_translations_v1';
  static const int _maxPersistedEntries = 300;

  final Map<String, String> _memoryCache = <String, String>{};
  bool _cacheLoaded = false;

  String _cacheKey(String text, String targetLang) {
    final normalized = text.trim();
    return '${targetLang.toLowerCase()}:${normalized.length}:${normalized.hashCode}';
  }

  Future<void> _ensureCacheLoaded() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          if (entry.value is String) {
            _memoryCache[entry.key.toString()] = entry.value as String;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _persistCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_memoryCache.length > _maxPersistedEntries) {
        final keysToKeep =
            _memoryCache.keys.skip(_memoryCache.length - _maxPersistedEntries);
        final trimmed = <String, String>{
          for (final k in keysToKeep) k: _memoryCache[k]!,
        };
        _memoryCache
          ..clear()
          ..addAll(trimmed);
      }
      await prefs.setString(_prefsKey, jsonEncode(_memoryCache));
    } catch (_) {}
  }

  /// Translates [text] into [targetLang] (`yo`, `ig`, `ha`, `en`).
  /// Returns `null` if translation fails or [text] is empty.
  Future<String?> translate({
    required String text,
    required String targetLang,
  }) async {
    final trimmed = text.trim();
    final lang = targetLang.toLowerCase().trim();
    if (trimmed.isEmpty || !{'en', 'yo', 'ig', 'ha'}.contains(lang)) {
      return null;
    }

    await _ensureCacheLoaded();
    final key = _cacheKey(trimmed, lang);
    final cached = _memoryCache[key];
    if (cached != null && cached.isNotEmpty) {
      return cached;
    }

    try {
      final resp = await AlwaysOnApiClient.instance.post(
        path: '/api/translate',
        fallbackFunctionId: '',
        useMediaWorker: true,
        body: <String, dynamic>{
          'text': trimmed,
          'targetLang': lang,
        },
        timeout: const Duration(seconds: 12),
      );
      if (resp.isOk) {
        final translated = resp.data['translatedText']?.toString().trim();
        if (translated != null && translated.isNotEmpty) {
          _memoryCache[key] = translated;
          await _persistCache();
          return translated;
        }
      }
    } catch (e) {
      debugPrint('TranslationApiService.translate error: $e');
    }
    return null;
  }
}
