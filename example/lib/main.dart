import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare.dart';

import 'constants.dart';

void main() => runApp(const MyApp());

/// This example only checks sandbox tokenization. It has no payment backend.
class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final _sdk = FlutterTapPaySdk();
  TapPayWebFieldsController? _fields;
  bool _ready = false;
  bool _busy = false;
  String _status = 'Supply sandbox settings to enable payment methods.';

  @override
  void initState() {
    super.initState();
    if (appId <= 0 || appKey.isEmpty) return;
    if (kIsWeb) {
      _status = 'Enter a sandbox card.';
      _fields = TapPayWebFieldsController(
        appId: appId,
        appKey: appKey,
        isSandbox: true,
        onValidityChanged: (valid) {
          if (mounted) setState(() => _ready = valid);
        },
        onLoadError: (message) {
          if (mounted) setState(() => _status = message);
        },
      );
    } else {
      unawaited(_initialize());
    }
  }

  Future<void> _initialize() async {
    var ready = false;
    try {
      final result = await _sdk.initTapPay(
        appId: appId,
        appKey: appKey,
        isSandbox: true,
      );
      ready = result?.success == true;
    } catch (_) {
      // Never log the provider response or configuration.
    }
    if (!mounted) return;
    setState(() {
      _ready = ready;
      _status = ready ? 'Sandbox ready.' : 'Sandbox setup failed.';
    });
  }

  Future<bool> _nativeCard() async {
    // Public TapPay test fixture. Never put a real card in source code.
    final result = await _sdk.getCardPrime(
      cardNumber: '4242424242424242',
      dueMonth: '12',
      dueYear: ((DateTime.now().year + 2) % 100).toString().padLeft(2, '0'),
      cvv: '123',
      isSandbox: true,
    );
    return result?.success == true && result?.prime?.isNotEmpty == true;
  }

  Future<bool> _wallet() async {
    final price = walletAmount.toDouble();
    if (defaultTargetPlatform == TargetPlatform.android) {
      final ready = await _sdk.initGooglePay(merchantName: merchantName);
      if (ready?.success != true) return false;
      final result = await _sdk.requestGooglePay(price: price);
      return result?.success == true && result?.prime?.isNotEmpty == true;
    }
    final ready = await _sdk.initApplePay(
      merchantId: appleMerchantId,
      merchantName: merchantName,
    );
    if (ready?.success != true) return false;
    final result = await _sdk.requestApplePay(
      cartItems: [CartItem(name: 'Sandbox item', price: price)],
    );
    if (result?.success != true || result?.prime?.isNotEmpty != true) {
      return false;
    }
    // No charge was made. A real integration reports its server's decision.
    await _sdk.applePayResult(result: false);
    return true;
  }

  Future<void> _run(Future<bool> Function() tokenize) async {
    if (_busy || !_ready) return;
    setState(() => _busy = true);
    var success = false;
    try {
      success = await tokenize();
    } catch (_) {
      // Show a generic message without exposing tokens or payment details.
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = success
          ? 'Prime generated and discarded. No payment was made.'
          : 'No prime received. Check your sandbox setup or retry.';
    });
  }

  @override
  void dispose() {
    _fields?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fields = _fields;
    final apple = defaultTargetPlatform == TargetPlatform.iOS;
    final walletConfigured = merchantName.isNotEmpty &&
        walletAmount > 0 &&
        (!apple || appleMerchantId.isNotEmpty);
    final enabled = _ready && !_busy;
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('TapPay sandbox')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_status),
              const SizedBox(height: 16),
              if (fields != null) ...[
                _exampleBox(
                    'Card number',
                    TapPayCardNumberField(
                      controller: fields,
                      style: const TextStyle(fontSize: 16),
                    )),
                Row(children: [
                  Expanded(
                      child: _exampleBox(
                          'Expiry',
                          TapPayExpiryField(
                            controller: fields,
                            placeholder: 'MM / YY',
                          ))),
                  const SizedBox(width: 12),
                  Expanded(
                      child: _exampleBox('Security code',
                          TapPaySecurityCodeField(controller: fields))),
                ]),
                FilledButton(
                  onPressed: enabled
                      ? () => _run(() async =>
                          (await fields.getPrime()).prime.isNotEmpty)
                      : null,
                  child: const Text('Test hosted card'),
                ),
              ] else if (!kIsWeb) ...[
                FilledButton(
                  onPressed: enabled ? () => _run(_nativeCard) : null,
                  child: const Text('Test sandbox card'),
                ),
                if (apple ||
                    defaultTargetPlatform == TargetPlatform.android) ...[
                  OutlinedButton(
                    onPressed: enabled && walletConfigured
                        ? () => _run(_wallet)
                        : null,
                    child: Text(apple ? 'Test Apple Pay' : 'Test Google Pay'),
                  ),
                  if (!walletConfigured)
                    const Text('Provide wallet settings to enable this test.'),
                  if (apple)
                    const Text('This demo closes Apple Pay as unpaid.'),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  // Decoration belongs to this example app, outside the plugin.
  Widget _exampleBox(String label, Widget field) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: InputDecorator(
          decoration: InputDecoration(
              labelText: label, border: const OutlineInputBorder()),
          child: SizedBox(height: 32, child: field),
        ),
      );
}
