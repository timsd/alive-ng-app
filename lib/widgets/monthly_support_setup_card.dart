import 'package:flutter/material.dart';

import '../services/payment_service.dart';

enum RecurringPaymentMethod {
  card,
  bankDirectDebit,
}

/// Reusable, responsive Monthly Recurring Support setup card used in both
/// Complete Profile (when choosing Financial / Both) and Profile > Monthly Donations.
class MonthlySupportSetupCard extends StatefulWidget {
  final String email;
  final String? userId;
  final String? initialAmountText;
  final VoidCallback? onCompleted;
  final ValueChanged<String>? onAmountChanged;

  const MonthlySupportSetupCard({
    super.key,
    required this.email,
    this.userId,
    this.initialAmountText,
    this.onCompleted,
    this.onAmountChanged,
  });

  @override
  State<MonthlySupportSetupCard> createState() =>
      _MonthlySupportSetupCardState();
}

class _MonthlySupportSetupCardState extends State<MonthlySupportSetupCard> {
  late final TextEditingController _amountCtrl;
  String _currency = 'NGN';
  RecurringPaymentMethod _method = RecurringPaymentMethod.card;
  bool _submitting = false;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _amountCtrl = TextEditingController(
      text: (widget.initialAmountText ?? '').trim(),
    );
    _amountCtrl.addListener(() {
      widget.onAmountChanged?.call(_amountCtrl.text.trim());
    });
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  List<String> _channelsFor(RecurringPaymentMethod m) {
    switch (m) {
      case RecurringPaymentMethod.card:
        return const ['card'];
      case RecurringPaymentMethod.bankDirectDebit:
        return const ['direct_debit', 'bank'];
    }
  }

  Future<void> _startRecurring() async {
    final email = widget.email.trim();
    if (email.isEmpty) {
      setState(() => _statusMsg = 'Please sign in with an email address first.');
      return;
    }
    final parsed = double.tryParse(_amountCtrl.text.trim().replaceAll(',', ''));
    if (parsed == null || parsed <= 0) {
      setState(() => _statusMsg = 'Please enter your preferred monthly amount.');
      return;
    }
    if (_currency == 'NGN' && parsed < 100) {
      setState(() => _statusMsg = 'Minimum monthly NGN amount is ₦100.');
      return;
    }
    if (_currency == 'USD' && parsed < 1) {
      setState(() => _statusMsg = 'Minimum monthly USD amount is \$1.');
      return;
    }

    setState(() {
      _submitting = true;
      _statusMsg = null;
    });

    try {
      final channels = _channelsFor(_method);
      final res = await PaymentService().processMonthlyDonation(
        amount: parsed,
        email: email,
        currency: _currency,
        metadata: {
          'designation': 'Monthly Ministry Support',
          'recurring': true,
          'recurring_method': _method.name,
          'channels': channels,
          if (widget.userId != null) 'appwrite_user_id': widget.userId,
        },
      );
      if (!mounted) return;
      if (res.success) {
        setState(() {
          _statusMsg =
              'Paystack checkout opened — complete authorization to activate your monthly support.';
        });
        widget.onCompleted?.call();
      } else {
        setState(() => _statusMsg = res.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMsg = 'Could not start setup. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sym = _currency == 'NGN' ? '₦' : '\$';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.8),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.verified_user_rounded,
                  color: theme.colorScheme.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Monthly Member Support',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'As an active member, monthly support keeps ALIVE Nigeria marching forward in her various projects.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              children: [
                _InfoBullet(
                  icon: Icons.lock_outline_rounded,
                  text:
                      'Secured by Paystack — card or bank details are never stored on ALIVE-NG App. Deactivate anytime in Profile.',
                ),
                const SizedBox(height: 6),
                _InfoBullet(
                  icon: Icons.info_outline_rounded,
                  text:
                      'One-time mandate check: Paystack may place a small ₦50–₦100 / \$1 verification charge (refunded or applied to your first gift).',
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'NGN', label: Text('₦ NGN (Naira)')),
              ButtonSegment(value: 'USD', label: Text('\$ USD (Dollar)')),
            ],
            selected: {_currency},
            onSelectionChanged: (s) {
              setState(() => _currency = s.first);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amountCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Monthly Amount ($_currency)',
              hintText: _currency == 'NGN' ? 'e.g. 5000' : 'e.g. 10',
              prefixText: '$sym ',
              prefixIcon: const Icon(Icons.payments_outlined),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              filled: true,
              fillColor: theme.colorScheme.surface,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Payment Method',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          _MethodTile(
            icon: Icons.credit_card_rounded,
            title: 'ATM / Debit Card',
            subtitle: 'Visa, Mastercard, or Verve via Paystack',
            selected: _method == RecurringPaymentMethod.card,
            onTap: () => setState(() => _method = RecurringPaymentMethod.card),
          ),
          const SizedBox(height: 8),
          _MethodTile(
            icon: Icons.account_balance_rounded,
            title: 'Bank Direct Debit (No ATM Card)',
            subtitle: 'Authorize recurring support directly from your bank',
            selected: _method == RecurringPaymentMethod.bankDirectDebit,
            onTap: () => setState(
                () => _method = RecurringPaymentMethod.bankDirectDebit),
          ),
          if (_statusMsg != null) ...[
            const SizedBox(height: 10),
            Text(
              _statusMsg!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _submitting ? null : _startRecurring,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: _submitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.autorenew_rounded, size: 18),
            label: Text(
              _submitting
                  ? 'Opening Paystack...'
                  : 'Set Up Monthly Support',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoBullet extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoBullet({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 15, color: theme.colorScheme.primary),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              height: 1.35,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _MethodTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _MethodTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: 0.12)
              : theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.outlineVariant,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 20,
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outline,
            ),
          ],
        ),
      ),
    );
  }
}
