/// Utilities for ensuring human-readable display names are shown in the UI and
/// exported reports, while keeping raw Appwrite/LiveKit user IDs strictly on
/// the backend.
library;

final RegExp _rawHexOrUuidPattern = RegExp(
  r'^[a-f0-9]{16,36}$|^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
  caseSensitive: false,
);

final RegExp _syntheticIdPrefixPattern = RegExp(
  r'^(user_|guest_|anon_|member_|uid_|id_)[a-z0-9_-]{4,}$',
  caseSensitive: false,
);

/// Returns true if [value] looks like an internal backend/LiveKit ID rather
/// than a person's display name.
bool looksLikeRawUserId(String? value) {
  final trimmed = value?.trim() ?? '';
  if (trimmed.isEmpty) return true;
  if (_rawHexOrUuidPattern.hasMatch(trimmed)) return true;
  if (_syntheticIdPrefixPattern.hasMatch(trimmed)) return true;
  // Long opaque no-space token containing digits (e.g. Appwrite unique IDs)
  if (!trimmed.contains(' ') &&
      trimmed.length >= 18 &&
      RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(trimmed) &&
      RegExp(r'\d').hasMatch(trimmed)) {
    return true;
  }
  return false;
}

/// Returns a clean, user-facing display name, stripping raw backend IDs and
/// falling back gracefully to [email] local-part (when present) or [fallback].
String sanitizeDisplayName(
  String? candidate, {
  String? email,
  String? identity,
  String fallback = 'ALIVE Member',
}) {
  final trimmed = candidate?.trim() ?? '';
  final cleanIdentity = identity?.trim() ?? '';
  if (trimmed.isNotEmpty &&
      (cleanIdentity.isEmpty || trimmed != cleanIdentity) &&
      !looksLikeRawUserId(trimmed)) {
    return trimmed;
  }

  final cleanEmail = email?.trim() ?? '';
  if (cleanEmail.contains('@')) {
    final local = cleanEmail.split('@').first.trim();
    if (local.isNotEmpty && !looksLikeRawUserId(local)) {
      return local;
    }
  }

  return fallback;
}

/// Extracts the best human-readable name from an Appwrite user profile map.
String extractProfileDisplayName(
  Map<String, dynamic> data, {
  String fallback = '',
}) {
  for (final key in const [
    'full_name',
    'fullName',
    'display_name',
    'displayName',
    'name',
  ]) {
    final v = data[key]?.toString().trim() ?? '';
    if (v.isNotEmpty && !looksLikeRawUserId(v)) return v;
  }

  final first =
      (data['first_name'] ?? data['firstName'] ?? '').toString().trim();
  final last = (data['last_name'] ?? data['lastName'] ?? '').toString().trim();
  final combined = [first, last].where((s) => s.isNotEmpty).join(' ');
  if (combined.isNotEmpty && !looksLikeRawUserId(combined)) return combined;

  final email = (data['email'] ?? '').toString().trim();
  if (email.contains('@')) {
    final local = email.split('@').first.trim();
    if (local.isNotEmpty && !looksLikeRawUserId(local)) return local;
  }

  return fallback;
}
