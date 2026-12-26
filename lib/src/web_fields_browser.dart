import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'flutter_tappay_sdk_spaceshare_web_impl.dart';
import 'web_fields_types.dart';

/// TPDirect.card has one callback and one set of iframes per document.
class WebFieldsSession {
  static WebFieldsSession? _active;
  final _sdk = FlutterTappaySdkWebImpl();
  final _hosts = <web.HTMLDivElement>[];
  void Function(TapPayWebFieldsStatus)? _onUpdate;
  bool _closed = false;

  Future<void> mount({
    required int appId,
    required String appKey,
    required bool isSandbox,
    required Map<FieldKind, FieldMount> fields,
    required void Function(TapPayWebFieldsStatus) onUpdate,
  }) async {
    final inputs = <String, Object>{};
    final styles = <String, Map<String, String>>{};
    for (final entry in fields.entries) {
      final field = entry.value;
      final host = field.element as web.HTMLDivElement;
      host.style.width = '100%';
      host.style.height = '100%';
      _hosts.add(host);
      inputs[entry.key.field] = {
        'element': host,
        'placeholder': field.placeholder,
      };
      final style = field.style;
      if (style != null) styles[entry.key.selector] = _inputStyle(style);
    }
    // HtmlElementView creates elements before Flutter inserts them into the DOM.
    for (var i = 0; _hosts.any((host) => !host.isConnected); i++) {
      if (_closed) return;
      if (i >= 150) throw StateError('TapPay Fields are not attached.');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    // Let the previous route finish disposing before taking ownership.
    await Future<void>.value();
    if (_closed) return;
    if (_active != null) throw StateError('TapPay Fields are already active.');
    _active = this;
    await _sdk.ensureLoaded();
    if (_closed) return;
    await _sdk.setupSDK(
      appId: appId,
      appKey: appKey,
      serverType: isSandbox ? 'sandbox' : 'production',
    );
    if (_closed) return;
    _sdk.card.callMethod<JSAny?>(
        'setup'.toJS,
        {
          'fields': inputs,
          'styles': styles,
          'isMaskCreditCardNumber': true,
          'maskCreditCardNumberRange': {'beginIndex': 6, 'endIndex': 11},
        }.jsify());
    _onUpdate = onUpdate;
    _sdk.card.callMethod<JSAny?>('onUpdate'.toJS, _update.toJS);
  }

  void _update(JSObject update) {
    if (_closed) return;
    final codes = update.getProperty<JSObject?>('status'.toJS);
    int code(String key) =>
        codes?.getProperty<JSNumber?>(key.toJS)?.toDartInt ?? 1;
    _onUpdate?.call((
      number: code('number'),
      expiry: code('expiry'),
      ccv: code('ccv'),
      canGetPrime:
          update.getProperty<JSBoolean?>('canGetPrime'.toJS)?.toDart == true,
    ));
  }

  Future<TapPayWebPrimeResult> getPrime() =>
      _sdk.getPrime(includeDeviceId: true);

  void close() {
    _closed = true;
    _onUpdate = null;
    if (_active == this) _active = null;
    // setup appends to each host. Clear surviving hosts on a partial unmount.
    for (final host in _hosts) {
      host.textContent = '';
    }
    _hosts.clear();
  }
}

// Restrict styles to TapPay's supported text properties. Layout is Flutter's.
Map<String, String> _inputStyle(TextStyle style) {
  final family = style.fontFamily;
  final color = style.color;
  return {
    if (family != null && !family.contains(RegExp(r'[;{}]')))
      'font-family': family,
    if (style.fontSize != null) 'font-size': '${style.fontSize}px',
    if (style.fontWeight != null)
      // Flutter 3.22 has no FontWeight.value.
      // ignore: deprecated_member_use
      'font-weight': '${(style.fontWeight!.index + 1) * 100}',
    if (style.fontStyle != null) 'font-style': style.fontStyle!.name,
    if (style.height != null) 'line-height': '${style.height}',
    if (color != null) 'color': _cssColor(color),
  };
}

String _cssColor(Color color) {
  // Flutter 3.22 has no Color.toARGB32().
  // ignore: deprecated_member_use
  final argb = color.value.toRadixString(16).padLeft(8, '0');
  return '#${argb.substring(2)}${argb.substring(0, 2)}';
}
