import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare.dart';

import 'constants.dart';
import 'hosts_stub.dart' if (dart.library.js_interop) 'hosts_web.dart';

void main() => runApp(const MyApp());

/// All controls and messages belong to the sandbox app.
class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  static const _config = TapPayConfig(
    appId: appId,
    appKey: appKey,
    isSandbox: true,
  );
  static const _testCard = CardInput(
    cardNumber: '4242424242424242',
    dueMonth: '12',
    dueYear: '30',
    cvv: '123',
  );

  late final _card = CreditCardController(_config, onStatusChanged: (_) {
    if (mounted) setState(() {});
  });
  final _apple = ApplePayController(_config);
  final _google = GooglePayController(_config);
  final _hosts = <int, Object>{};
  bool _ready = false;
  bool _busy = false;
  bool _useNativeForm = false;
  bool _attachingForm = false;
  int _formVersion = 0;
  String _status = 'Supply sandbox settings to enable payment methods.';

  @override
  void initState() {
    super.initState();
    if (appId > 0 && appKey.isNotEmpty) {
      _status = 'Checking sandbox availability…';
      unawaited(_prepare());
    }
  }

  WalletOrder _order(String id) => WalletOrder(
        merchantName: merchantName,
        merchantId: id,
        amount: walletAmount.toDouble(),
        label: 'Sandbox order',
      );

  Future<void> _prepare() async {
    final messages = <String>[];
    Future<void> check(String name, Future<void> Function() prepare) async {
      if (!mounted) return;
      try {
        await prepare();
        messages.add('$name ready');
      } on TapPayException catch (error) {
        messages.add('$name ${error.code.name}');
      }
    }

    await check('Card', _card.prepare);
    if (merchantName.isNotEmpty && walletAmount > 0) {
      if (appleMerchantId.isNotEmpty) {
        await check('Apple Pay', () => _apple.prepare(_order(appleMerchantId)));
      }
      await check(
          'Google Pay', () => _google.prepare(_order(googleMerchantId)));
    }
    if (!mounted) return;
    setState(() {
      _ready = true;
      _status = messages.join(' · ');
    });
  }

  Future<void> _mount(int index, Object host) async {
    _hosts[index] = host;
    if (_hosts.length != 3) return;
    final current = List.generate(3, (i) => _hosts[i]!);
    try {
      await waitForHosts(current);
      if (!mounted ||
          !listEquals(current, List.generate(3, (i) => _hosts[i]!))) {
        return;
      }
      await _card.attach(WebCardFields(
          number: current[0], expiry: current[1], ccv: current[2]));
    } on TapPayException catch (error) {
      if (mounted) setState(() => _status = 'Card ${error.code.name}');
    }
  }

  void _toggleNativeForm(bool enabled) {
    if (_busy || enabled == _useNativeForm) return;
    _formVersion++;
    if (!enabled) _card.detach();
    setState(() {
      _useNativeForm = enabled;
      _attachingForm = enabled;
      _status = enabled
          ? 'Connecting the sandbox form…'
          : 'Using the built-in sandbox card.';
    });
  }

  Future<void> _attachNativeForm(int version, int viewId) async {
    bool active() => mounted && _useNativeForm && version == _formVersion;
    if (!active()) return;
    String message;
    try {
      await _card.attachNativeForm(viewId);
      message = 'Enter a sandbox test card in the TapPay form.';
    } on TapPayException catch (error) {
      message =
          'Form unavailable (${error.code.name}). Toggle it off to reset.';
    }
    if (!active()) return;
    setState(() {
      _attachingForm = false;
      _status = message;
    });
  }

  Widget _nativeForm() {
    final version = _formVersion;
    void attach(int viewId) => unawaited(_attachNativeForm(version, viewId));
    const type = CreditCardController.nativeFormViewType;
    final view = defaultTargetPlatform == TargetPlatform.iOS
        ? UiKitView(viewType: type, onPlatformViewCreated: attach)
        : AndroidView(viewType: type, onPlatformViewCreated: attach);
    // Reserve two rows and a finite width, including in narrow split views.
    return LayoutBuilder(
      key: ValueKey(version),
      builder: (context, bounds) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: bounds.maxWidth < 280 ? 280 : bounds.maxWidth,
          height: 120,
          child: view,
        ),
      ),
    );
  }

  Future<void> _request(Future<TapPayPrime> Function() request) async {
    setState(() => _busy = true);
    String message;
    try {
      // Start wallet authorization in the click handler, with no prior await.
      final result = await request();
      // This example has no backend. Discard the prime and close iOS unpaid.
      await result.applePayCompletion?.complete(paid: false);
      message = 'Sandbox prime received and discarded. No charge.';
    } on TapPayException catch (error) {
      message = 'Sandbox request failed (${error.code.name}).';
    }
    if (!mounted) return;
    setState(() {
      _status = message;
      _busy = false;
    });
  }

  @override
  void dispose() {
    unawaited(_card.dispose());
    unawaited(_apple.dispose());
    unawaited(_google.dispose());
    super.dispose();
  }

  Widget _field(String label, int index) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: InputDecorator(
          decoration: InputDecoration(
              labelText: label, border: const OutlineInputBorder()),
          child: SizedBox(
            height: 38,
            child: HtmlElementView.fromTagName(
              tagName: 'div',
              onElementCreated: (element) => _mount(index, element),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final enabled = _ready && !_busy && !_attachingForm;
    final useFields = kIsWeb || _useNativeForm;
    final native = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android);
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('TapPay sandbox')),
        body: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: _useNativeForm ? 16 : 24,
              vertical: 24,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Tokenization only. No payments are submitted.'),
                  const SizedBox(height: 16),
                  Text(_status),
                  const SizedBox(height: 24),
                  if (kIsWeb && _ready && _card.isAvailable) ...[
                    _field('Test card number', 0),
                    _field('Expiry MM / YY', 1),
                    _field('Security code', 2),
                  ],
                  if (native && _ready && _card.isAvailable) ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Use native TapPay form'),
                      subtitle: Text(_useNativeForm
                          ? 'Sandbox test cards only'
                          : 'Using the built-in sandbox card'),
                      value: _useNativeForm,
                      onChanged: _busy ? null : _toggleNativeForm,
                    ),
                    if (_useNativeForm) _nativeForm(),
                  ],
                  FilledButton(
                    onPressed: enabled &&
                            (useFields ? _card.canGetPrime : _card.isAvailable)
                        ? () => _request(() => useFields
                            ? _card.getPrime()
                            : _card.getPrime(_testCard))
                        : null,
                    child: const Text('Test card prime'),
                  ),
                  OutlinedButton(
                    onPressed: enabled && _apple.isAvailable
                        ? () => _request(_apple.getPrime)
                        : null,
                    child: const Text('Test Apple Pay'),
                  ),
                  OutlinedButton(
                    onPressed: enabled && _google.isAvailable
                        ? () => _request(_google.getPrime)
                        : null,
                    child: const Text('Test Google Pay'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
