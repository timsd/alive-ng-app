import 'package:flutter/material.dart';

import '../services/payment_service.dart';

enum RecurringPaymentMethod {
  card,
  bankDirectDebit,
  allAvailable,
}

/// Reusable, persuasive Monthly Recurring Support setup card used in both
/// Complete Profile (when choosing Financial / Both) and Profile > Monthly Donations.
class MonthlySupportSetupCard extends StatefulWidget {
  final String email;
  final String? userId;
  final String? initialAmountText;
  final bool showSkipButton;
  final VoidCallback? onSkip;
  final VoidCallback? onCompleted;
  final ValueChanged<String>? onAmountChanged;

  const MonthlySupportSetupCard({
    super.key,
    required this.email,
    this.userId,
    this.initialAmountText,
    this.showSkipButton = false,
    this.onSkip,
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
  RecurringPaymentMethod _method = RecurringPaymentMethod.allAvailable;
  bool _submitting = false;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _amountCtrl = TextEditingController(
      text: (widget.initialAmountText ?? '').trim().isNotEmpty
          ? widget.initialAmountText!.trim()
          : '5000',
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

  List<String>? _channelsFor(RecurringPaymentMethod m) {
    switch (m) {
      case RecurringPaymentMethod.card:
        return const ['card'];
      case RecurringPaymentMethod.bankDirectDebit:
        return const ['direct_debit', 'bank'];
      case RecurringPaymentMethod.allAvailable:
        return null;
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
      setState(() => _statusMsg = 'Enter a valid monthly amount.');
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
          if (channels != null) 'channels': channels,
          if (widget.userId != null) 'appwrite_user_id': widget.userId,
        },
      );
      if (!mounted) return;
      if (res.success) {
        setState(() {
          _statusMsg =
              'Paystack checkout opened! Complete the authorization to activate your monthly support.';
        });
        widget.onCompleted?.call();
      } else {
        setState(() => _statusMsg = res.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMsg = 'Could not start setup: $e');
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final presets = _currency == 'NGN'
        ? const ['2000', '5000', '10000', '25000']
        : const ['5', '10', '25', '50'];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.verified_user_rounded,
                  color: theme.colorScheme.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Activate Monthly Member Support',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'As an active member, monthly support keeps ALIVE Nigeria marching forward in her various projects, campus evangelism, mission outreaches etc. without you having to remember each month.',
            style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '• Secured with Paystack — your card or bank details are never stored on the ALIVE app.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Text(
                  '• No ATM card? Choose Bank Direct Debit / All Options to authorize directly from your bank.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Text(
                  '• One-time mandate check: Paystack may place a small verification charge (₦50–₦100 or \$1, refunded or applied to your first gift). You can deactivate anytime under your Profile.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'NGN', label: Text('₦ NGN')),
                  ButtonSegment(value: 'USD', label: Text('\$ USD')),
                ],
                selected: {_currency},
                onSelectionChanged: (s) {
                  setState(() {
                    _currency = s.first;
                    _amountCtrl.text = _currency == 'NGN' ? '5000' : '10';
                  });
                },
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Monthly ($_currency)',
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: presets.map((p) {
              final sym = _currency == 'NGN' ? '₦' : '\$';
              return ActionChip(
                label: Text('$sym$p'),
                onPressed: () => setState(() => _amountCtrl.text = p),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          Text(
            'Payment Method',
            style: theme.textTheme.labelMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('All Paystack Options'),
                selected: _method == RecurringPaymentMethod.allAvailable,
                onSelected: (_) => setState(
                    () => _method = RecurringPaymentMethod.allAvailable),
              ),
              ChoiceChip(
                label: const Text('Bank Direct Debit (No Card)'),
                selected: _method == RecurringPaymentMethod.bankDirectDebit,
                onSelected: (_) => setState(
                    () => _method = RecurringPaymentMethod.bankDirectDebit),
              ),
              ChoiceChip(
                label: const Text('ATM / Debit Card'),
                selected: _method == RecurringPaymentMethod.card,
                onSelected: (_) =>
                    setState(() => _method = RecurringPaymentMethod.card),
              ),
            ],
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
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _submitting ? null : _startRecurring,
                icon: _submitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.autorenew_rounded, size: 18),
                label: Text(_submitting
                    ? 'Connecting to Paystack...'
                    : 'Set Up Monthly Support'),
              ),
              if (widget.showSkipButton)
                TextButton(
                  onPressed: widget.onSkip,
                  child: const Text('Skip for now (Set up later under Profile)'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
