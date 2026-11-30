import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n_extensions.dart';
import '../services/auth_service.dart';

/// Non-intrusive card shown on ProfileScreen when a signed-in email/password
/// user has not yet verified their email address.
class EmailVerificationBanner extends StatefulWidget {
  final String email;
  final Future<bool> Function() onCheckVerified;
  final Future<void> Function()? onSendOverride;

  const EmailVerificationBanner({
    super.key,
    required this.email,
    required this.onCheckVerified,
    this.onSendOverride,
  });

  @override
  State<EmailVerificationBanner> createState() =>
      _EmailVerificationBannerState();
}

class _EmailVerificationBannerState extends State<EmailVerificationBanner> {
  bool _isSending = false;
  bool _isChecking = false;
  int _cooldownSeconds = 0;
  Timer? _cooldownTimer;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    super.dispose();
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSeconds = 60);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds -= 1);
      }
    });
  }

  Future<void> _sendLink() async {
    if (_isSending || _cooldownSeconds > 0) return;
    setState(() => _isSending = true);
    try {
      if (widget.onSendOverride != null) {
        await widget.onSendOverride!();
      } else {
        await AuthService.instance.resendEmailVerification();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Verification email sent to ${widget.email}. Open it and tap the link to verify.',
            ),
          ),
        );
      _startCooldown();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: const Text(
              'Unable to send verification email right now. Please try again shortly.',
            ),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _checkStatus() async {
    if (_isChecking) return;
    setState(() => _isChecking = true);
    try {
      final verified = await widget.onCheckVerified();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              verified
                  ? 'Email verified! Thank you.'
                  : 'Not verified yet — please tap the link in your verification email first.',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _isChecking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
    final bg = isDark
        ? const Color(0xFF451A03).withValues(alpha: 0.45)
        : const Color(0xFFFFFBEB);
    final border = isDark
        ? const Color(0xFFF59E0B).withValues(alpha: 0.4)
        : const Color(0xFFFCD34D);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.mark_email_unread_outlined, color: accent, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.verify_your_email_address,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Confirm ${widget.email} with one tap from your inbox to secure your ALIVE Nigeria account.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed:
                      (_isSending || _cooldownSeconds > 0) ? null : _sendLink,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    _isSending
                        ? l10n.sending
                        : _cooldownSeconds > 0
                            ? 'Sent (${_cooldownSeconds}s)'
                            : l10n.send_link,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  onPressed: _isChecking ? null : _checkStatus,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    _isChecking ? l10n.checking : l10n.ive_verified,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
