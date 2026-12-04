import '../../../core/localization/driver_copy.dart';
import 'dart:async';
import 'package:uuid/uuid.dart';
import 'package:flutter/material.dart';

import '../../../core/utils/currency_formatter.dart';
import '../../../core/widgets/primary_button.dart';
import '../../../services/top_up_service.dart';
import '../../../services/driver_profile_service.dart';
import '../../../services/api_client.dart';
import '../../shared/widgets/feature_templates.dart';

const _topUpMethods = [
  ('MTN MOMO', 'MTN Mobile Money'),
  ('Orange Money', 'Orange Money'),
];

class TopUpScreen extends StatefulWidget {
  const TopUpScreen({super.key});

  @override
  State<TopUpScreen> createState() => _TopUpScreenState();
}

class _TopUpScreenState extends State<TopUpScreen> {
  final _service = TopUpService();
  late final _phoneController = TextEditingController(
    text: _localPhone(DriverProfileService.instance.profile.value.phone),
  );
  final _amountController = TextEditingController();
  double _amount = 2000;
  String _method = _topUpMethods.first.$1;
  bool _isSubmitting = false;
  String _attemptKey = const Uuid().v4();
  String? _paymentId;
  String? _paymentMessage;
  Timer? _pollTimer;
  bool _checking = false;
  String? _phoneError;
  String? _amountError;

  String _localPhone(String raw) {
    var digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.startsWith('00237')) digits = digits.substring(5);
    if (digits.length == 12 && digits.startsWith('237')) {
      digits = digits.substring(3);
    }
    return RegExp(r'^6\d{8}$').hasMatch(digits) ? digits : '';
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _phoneController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSubmitting || _paymentId != null) return;
    final copy = DriverCopy.of(context);
    final phone = _localPhone(_phoneController.text);
    final validAmount =
        _amount.isFinite && _amount > 0 && _amount == _amount.roundToDouble();
    setState(() {
      _phoneError = phone.isEmpty
          ? copy.t(
              'Enter a Cameroon mobile number.',
              'Saisissez un numéro mobile camerounais.',
            )
          : null;
      _amountError = validAmount
          ? null
          : copy.t(
              'Enter a whole FCFA amount.',
              'Saisissez un montant entier en FCFA.',
            );
    });
    if (phone.isEmpty || !validAmount) {
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      final session = await _service.createCommissionWalletTopUp(
        amount: _amount,
        paymentMethod: _method,
        phoneNumber: phone,
        idempotencyKey: _attemptKey,
      );
      if (!mounted) return;

      if (session.paymentId.isEmpty) {
        throw StateError('Payment reference is missing.');
      }
      setState(() {
        _paymentId = session.paymentId;
        _paymentMessage = DriverCopy.current.t(
          'Approve the payment on your phone. Waiting for confirmation.',
          'Validez le paiement sur votre téléphone. Confirmation en attente.',
        );
      });
      _pollTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _checkPayment(),
      );
      await _checkPayment();
    } catch (error) {
      if (!mounted) return;
      final declined =
          error is ApiException &&
          (const {
            'PAYUNIT_PAYMENT_REJECTED',
            'PAYUNIT_GATEWAY_MISSING',
            'PAYMENTS_NOT_CONFIGURED',
            'PAYMENT_INIT_FAILED',
            'INVALID_AMOUNT',
            'INVALID_PHONE',
          }.contains(error.code));
      if (declined) _attemptKey = const Uuid().v4();
      setState(
        () => _paymentMessage = declined
            ? copy.t(
                'Payment could not start. Check your details or choose another method.',
                'Paiement impossible. Vérifiez vos informations ou choisissez un autre mode.',
              )
            : copy.t(
                'Could not confirm the request. Try again to check it.',
                'Envoi incertain. Réessayez pour vérifier la demande.',
              ),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _checkPayment() async {
    if (_checking || _paymentId == null || !mounted) return;
    _checking = true;
    try {
      final status = await _service.paymentStatus(_paymentId!);
      if (!mounted) return;
      if (status == 'SUCCESS') {
        _pollTimer?.cancel();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              DriverCopy.current.t('Top-up confirmed.', 'Recharge confirmée.'),
            ),
          ),
        );
        Navigator.pop(context, true);
      } else if (status == 'FAILED' || status == 'CANCELLED') {
        _pollTimer?.cancel();
        setState(() {
          _paymentId = null;
          _attemptKey = const Uuid().v4();
          _paymentMessage = DriverCopy.current.t(
            'Payment declined. You can try again.',
            'Paiement refusé. Vous pouvez réessayer.',
          );
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _paymentMessage = DriverCopy.current.t(
            'Confirmation unavailable. Check again; do not submit another payment.',
            'Confirmation indisponible. Vérifiez à nouveau sans refaire le paiement.',
          ),
        );
      }
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = DriverCopy.of(context);
    return FeatureScaffold(
      title: copy.t('Top Up Wallet', 'Recharger le portefeuille'),
      children: [
        if (_paymentMessage != null) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              _paymentMessage ?? '',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (_paymentId != null)
            TextButton(
              onPressed: _checkPayment,
              child: Text(copy.t('Check payment', 'Vérifier le paiement')),
            ),
          const SizedBox(height: 16),
        ],
        if (_paymentId == null) ...[
          Text(
            copy.t('Select Amount', 'Choisir le montant'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [1000.0, 2000.0, 5000.0, 10000.0]
                .map(
                  (value) => ChoiceChip(
                    label: Text(
                      '${CurrencyFormatter.format(value, withCode: false)} FCFA',
                    ),
                    selected: _amount == value,
                    onSelected: _isSubmitting
                        ? null
                        : (_) => setState(() {
                            _amountController.clear();
                            _amount = value;
                            _amountError = null;
                          }),
                  ),
                )
                .toList(),
          ),
          SizedBox(height: 14),
          TextFormField(
            controller: _amountController,
            enabled: !_isSubmitting,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: copy.t('Other Amount', 'Autre montant'),
              suffixText: 'FCFA',
              errorText: _amountError,
            ),
            onChanged: (value) => setState(() {
              _amount = double.tryParse(value.trim()) ?? 0;
              _amountError = null;
            }),
          ),
          SizedBox(height: 20),
          Text(
            copy.t('Payment Method', 'Mode de paiement'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _topUpMethods
                .map(
                  (method) => ChoiceChip(
                    label: Text(method.$2),
                    selected: _method == method.$1,
                    onSelected: _isSubmitting
                        ? null
                        : (_) => setState(() => _method = method.$1),
                  ),
                )
                .toList(),
          ),
          SizedBox(height: 14),
          TextFormField(
            controller: _phoneController,
            enabled: !_isSubmitting,
            autofillHints: const [AutofillHints.telephoneNumber],
            keyboardType: TextInputType.phone,
            onChanged: (_) {
              if (_phoneError != null) setState(() => _phoneError = null);
            },
            decoration: InputDecoration(
              labelText: copy.t('Mobile Money Number', 'Numéro Mobile Money'),
              hintText: '6XX XXX XXX',
              errorText: _phoneError,
            ),
          ),
          SizedBox(height: 20),
          PrimaryButton(
            label:
                '${copy.t('Top Up', 'Recharger')} ${CurrencyFormatter.format(_amount.isFinite ? _amount : 0, withCode: false)} FCFA',
            isLoading: _isSubmitting,
            onPressed: _isSubmitting || _paymentId != null ? null : _submit,
          ),
        ],
      ],
    );
  }
}
