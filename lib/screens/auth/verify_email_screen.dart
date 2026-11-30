import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../constants/app_constants.dart';
import '../../providers/appwrite_auth_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/language_provider.dart';
import '../../services/auth_service.dart';
import '../../widgets/custom_app_bar.dart';

enum _VerifyEmailStatus { verifying, verified, expiredOrInvalid }

/// Handles one-click email verification links from Appwrite:
/// `https://app.alivenigeria.org/verify-email?userId=...&secret=...`
///
/// Automatically verifies the account on mount without asking the user to copy
/// or paste any technical codes, refreshes the active session so the Verified
/// status updates immediately, and offers a one-tap resend if the link has
/// expired or was opened without valid parameters.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  final String? userId;
  final String? secret;

  /// Optional test seam to override the network verification call.
  final Future<void> Function(String userId, String secret)? onVerifyOverride;

  /// Optional test seam to override the resend verification email call.
  final Future<void> Function()? onResendOverride;

  const VerifyEmailScreen({
    super.key,
    this.userId,
    this.secret,
    this.onVerifyOverride,
    this.onResendOverride,
  });

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  _VerifyEmailStatus _status = _VerifyEmailStatus.verifying;
  String? _statusMessage;
  bool _isResending = false;
  int _resendCooldown = 0;
  Timer? _cooldownTimer;

  String get _userId => widget.userId?.trim() ?? '';
  String get _secret => widget.secret?.trim() ?? '';
  bool get _hasValidParams => _userId.isNotEmpty && _secret.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_hasValidParams) {
      _status = _VerifyEmailStatus.verifying;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _verify();
      });
    } else {
      _status = _VerifyEmailStatus.expiredOrInvalid;
      _statusMessage =
          'This verification link is incomplete or has expired. Tap the verification button in your latest ALIVE Nigeria email, or request a fresh link below.';
    }
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    super.dispose();
  }

  Future<void> _verify() async {
    setState(() {
      _status = _VerifyEmailStatus.verifying;
      _statusMessage = null;
    });

    try {
      if (widget.onVerifyOverride != null) {
        await widget.onVerifyOverride!(_userId, _secret);
      } else {
        await AuthService.instance.completeEmailVerification(
          userId: _userId,
          secret: _secret,
        );
        // Refresh Riverpod auth & profile providers so badges flip immediately.
        try {
          await ref.read(authGatewayProvider).getCurrentUser();
          ref.invalidate(currentUserProfileProvider);
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        _status = _VerifyEmailStatus.verified;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _VerifyEmailStatus.expiredOrInvalid;
        _statusMessage = _friendlyError(e);
      });
    }
  }

  Future<void> _resendVerification() async {
    if (_isResending || _resendCooldown > 0) return;

    setState(() => _isResending = true);
    try {
      if (widget.onResendOverride != null) {
        await widget.onResendOverride!();
      } else {
        await AuthService.instance.resendEmailVerification();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'A fresh verification email is on its way! Open it and tap the button to verify.',
          ),
        ),
      );
      _startCooldown();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Please sign in first, then tap "Send Link" from your Profile screen to receive a fresh verification email.',
          ),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _isResending = false);
    }
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _resendCooldown = 60);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendCooldown <= 1) {
        timer.cancel();
        setState(() => _resendCooldown = 0);
      } else {
        setState(() => _resendCooldown -= 1);
      }
    });
  }

  String _friendlyError(Object e) {
    final lower = e.toString().toLowerCase();
    if (lower.contains('expired') || lower.contains('invalid')) {
      return 'This verification link has expired or has already been used. Request a fresh link below and tap the button in your email.';
    }
    return 'We could not verify your email with this link. Please request a fresh verification email below.';
  }

  void _continueToApp() {
    final isSignedIn = ref.read(currentUserProvider) != null ||
        AuthService.instance.isAuthenticated;
    context.go(isSignedIn ? AppConstants.homeRoute : AppConstants.authRoute);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(appLocalizationsProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isSignedIn = ref.watch(currentUserProvider) != null ||
        AuthService.instance.isAuthenticated ||
        widget.onResendOverride != null;

    return Scaffold(
      appBar: CustomAppBar(
        title: l10n.verify_email_title,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Card(
              elevation: 2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: switch (_status) {
                  _VerifyEmailStatus.verifying =>
                    _buildVerifying(theme, colorScheme, l10n),
                  _VerifyEmailStatus.verified =>
                    _buildVerified(theme, isSignedIn, l10n),
                  _VerifyEmailStatus.expiredOrInvalid =>
                    _buildExpiredOrInvalid(theme, colorScheme, isSignedIn, l10n),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVerifying(ThemeData theme, ColorScheme colorScheme, dynamic l10n) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        SizedBox(
          width: 48,
          height: 48,
          child: CircularProgressIndicator(
            strokeWidth: 3.5,
            color: colorScheme.primary,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          l10n.verifying_your_email,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          l10n.verifying_email_desc,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildVerified(ThemeData theme, bool isSignedIn, dynamic l10n) {
    final colorScheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(
          Icons.verified_rounded,
          size: 64,
          color: Colors.green,
        ),
        const SizedBox(height: 16),
        Text(
          l10n.email_verified_title,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          l10n.email_verified_desc,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _continueToApp,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(isSignedIn ? l10n.continue_to_alive : l10n.sign_in),
        ),
      ],
    );
  }

  Widget _buildExpiredOrInvalid(
    ThemeData theme,
    ColorScheme colorScheme,
    bool isSignedIn,
    dynamic l10n,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(
          Icons.mark_email_unread_rounded,
          size: 56,
          color: Colors.amber.shade700,
        ),
        const SizedBox(height: 14),
        Text(
          l10n.verification_link_expired,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 10),
        Text(
          _statusMessage ??
              'This verification link is no longer valid. Request a fresh link and tap the button in your email.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            if (isSignedIn) ...[
              Expanded(
                child: OutlinedButton(
                  onPressed: (_isResending || _resendCooldown > 0)
                      ? null
                      : _resendVerification,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    _isResending
                        ? l10n.sending
                        : _resendCooldown > 0
                            ? '${l10n.resend_link} (${_resendCooldown}s)'
                            : l10n.resend_link,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: OutlinedButton(
                onPressed: _continueToApp,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  isSignedIn ? l10n.go_home : l10n.sign_in,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
