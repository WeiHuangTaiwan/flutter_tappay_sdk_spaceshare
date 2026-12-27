import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'types.dart';

@JS('TPDirect')
external JSObject? get _tpDirect;

@JS('google')
external JSObject? get _google;

const _tapPayUrl = 'https://js.tappaysdk.com/sdk/tpdirect/v5.27.0';
const _googleUrl = 'https://pay.google.com/gp/p/js/pay.js';

JSAny? _property(JSObject? obj, String key) =>
    obj?.getProperty<JSAny?>(key.toJS);

JSObject? _object(JSAny? value) =>
    value != null && value.isA<JSObject>() ? value as JSObject : null;

String? _string(JSAny? value) {
  if (value == null || !value.isA<JSString>()) return null;
  final text = (value as JSString).toDart.trim();
  return text.isEmpty ? null : text;
}

int? _number(JSAny? value) {
  if (value == null || !value.isA<JSNumber>()) return null;
  final n = (value as JSNumber).toDartDouble;
  return n.isFinite && n == n.truncateToDouble() ? n.toInt() : null;
}

bool _flag(JSObject? obj, String key) {
  final value = _property(obj, key);
  return value != null && value.isA<JSBoolean>() && (value as JSBoolean).toDart;
}

bool _googleLoaded() {
  final payments = _object(_property(_google, 'payments'));
  final api = _object(_property(payments, 'api'));
  return _property(api, 'PaymentsClient')?.isA<JSFunction>() == true;
}

// A host can supply its own SDK. Share even an in-flight script load by
// registering listeners on the same DOM node. Never remove host-owned scripts.
Future<void> _load(String url, String selector, bool Function() ready) async {
  if (ready()) return;
  final existing = web.document.querySelector(selector);
  final script = existing ?? web.HTMLScriptElement();
  final loaded = Completer<void>();
  void finish(web.Event event) {
    if (loaded.isCompleted) return;
    if (event.type == 'load' && ready()) {
      loaded.complete();
    } else {
      loaded.completeError(const TapPayException(TapPayError.unavailable));
    }
  }

  final listener = finish.toJS;
  script.addEventListener('load', listener);
  script.addEventListener('error', listener);
  try {
    if (existing == null) {
      final tag = script as web.HTMLScriptElement;
      tag.src = url;
      if (url == _tapPayUrl) {
        tag.integrity = 'sha256-Y5DT7PyroMWbvhccTEqrBQ5j4F4Lmf7mkRi6OdK6evM=';
        tag.crossOrigin = 'anonymous';
      }
      web.document.head!.appendChild(tag);
    }
    await loaded.future.timeout(const Duration(seconds: 10),
        onTimeout: () => throw const TapPayException(TapPayError.timedOut));
  } finally {
    script.removeEventListener('load', listener);
    script.removeEventListener('error', listener);
    if (existing == null && !ready()) script.remove();
  }
}

// TPDirect owns page-wide callback slots and hidden communication frames.
// Re-running setupSDK replaces the receiving frame while it is still loading.
class _Page {
  static _Page? current;

  final JSObject sdk;
  final TapPayConfig config;
  final pending = <PaymentMethod>{};
  _Page(this.sdk, this.config);

  static _Page initialize(TapPayConfig config) {
    final sdk = _tpDirect!;
    final page = current;
    if (page != null && page.sdk == sdk) {
      if (page.config.appId != config.appId ||
          page.config.appKey != config.appKey ||
          page.config.isSandbox != config.isSandbox) {
        throw const TapPayException(TapPayError.invalidConfiguration);
      }
      return page;
    }
    sdk.callMethod<JSAny?>('setupSDK'.toJS, config.appId.toJS,
        config.appKey.toJS, (config.isSandbox ? 'sandbox' : 'production').toJS);
    return current = _Page(sdk, config);
  }

  JSObject module(String key) {
    final api = _object(_property(sdk, key));
    if (api == null || _property(api, 'getPrime')?.isA<JSFunction>() != true) {
      throw const TapPayException(TapPayError.unavailable);
    }
    return api;
  }

  // The outer controller may time out or be disposed. Only the provider's
  // actual callback frees this slot. If it never arrives, reload the page
  // before retrying. Replacing a live callback could return A's token to B.
  Future<T> invoke<T>(PaymentMethod method, JSObject module, String name,
      T Function(JSAny?, JSAny?, JSAny?) project,
      {JSAny? request}) async {
    if (!pending.add(method)) throw const TapPayException(TapPayError.busy);
    final result = Completer<T>();
    void callback(JSAny? first, [JSAny? second, JSAny? third]) {
      if (result.isCompleted) return;
      try {
        result.complete(project(first, second, third));
      } on TapPayException catch (failure) {
        result.completeError(failure);
      } catch (_) {
        result
            .completeError(const TapPayException(TapPayError.providerFailure));
      }
    }

    try {
      // No await before getPrime. The browser must still see the user's click.
      if (request == null) {
        module.callMethod<JSAny?>(name.toJS, callback.toJS);
      } else {
        module.callMethod<JSAny?>(name.toJS, request, callback.toJS);
      }
      return await result.future;
    } on TapPayException {
      rethrow;
    } catch (_) {
      throw const TapPayException(TapPayError.providerFailure);
    } finally {
      pending.remove(method);
    }
  }
}

/// One adapter per controller. All adapters share TPDirect's document-level
/// setup. A host may preload the provider scripts but must leave setupSDK and
/// wallet configuration to the controllers. Reload to change the app or mode.
class WebAdapter {
  late _Page _page;
  bool _disposed = false;
  Object? _attachment;
  void Function(CardStatus)? _onUpdate;
  final _hosts = <web.HTMLDivElement>[];
  final _frames = <web.Element>[];

  /// Loads scripts and checks readiness without displaying fields or a sheet.
  /// TPDirect may create hidden communication frames during setup.
  Future<void> prepare(
      TapPayConfig config, PaymentMethod method, WalletOrder? order) async {
    try {
      if (method == PaymentMethod.googlePay) {
        await _load(_googleUrl, 'script[src^="$_googleUrl"]', _googleLoaded);
      }
      if (_disposed) throw const TapPayException(TapPayError.disposed);
      await _load(
          _tapPayUrl,
          'script[src^="https://js.tappaysdk.com/sdk/tpdirect/"],'
          'script[src^="https://js.tappaysdk.com/tpdirect/"]',
          () => _tpDirect != null);
      if (_disposed) throw const TapPayException(TapPayError.disposed);
      _page = _Page.initialize(config);
      if (_page.pending.contains(method)) {
        throw const TapPayException(TapPayError.busy);
      }
      switch (method) {
        case PaymentMethod.creditCard:
          _page.module('card');
          break;
        case PaymentMethod.googlePay:
          await _prepareGoogle(order!);
          break;
        case PaymentMethod.applePay:
          await _prepareApple(order!);
          break;
      }
    } on TapPayException {
      rethrow;
    } catch (_) {
      throw const TapPayException(TapPayError.providerFailure);
    }
  }

  static const _networks = ['AMEX', 'JCB', 'MASTERCARD', 'VISA'];

  Future<void> _prepareGoogle(WalletOrder order) {
    final api = _page.module('googlePay');
    api.callMethod<JSAny?>(
        'setupGooglePay'.toJS,
        {
          if (order.merchantId.trim().isNotEmpty)
            'googleMerchantId': order.merchantId.trim(),
          'merchantName': order.merchantName,
          'allowedCardAuthMethods': ['PAN_ONLY', 'CRYPTOGRAM_3DS'],
        }.jsify());
    final request = {
      'allowedNetworks': _networks,
      'price': order.amount.toString(),
      'currency': order.currencyCode,
    }.jsify();
    return _page
        .invoke<void>(PaymentMethod.googlePay, api, 'setupPaymentRequest',
            (error, result, _) {
      if (error != null) throw _failure(_object(error));
      if (!_flag(_object(result), 'canUseGooglePay')) {
        throw const TapPayException(TapPayError.unavailable);
      }
    }, request: request);
  }

  Future<void> _prepareApple(WalletOrder order) {
    final api = _page.module('paymentRequestApi');
    if (api.callMethod<JSBoolean>('checkAvailability'.toJS).toDart != true) {
      throw const TapPayException(TapPayError.unavailable);
    }
    api.callMethod<JSAny?>(
        'setupApplePay'.toJS,
        {
          'merchantIdentifier': order.merchantId,
          'countryCode': order.countryCode,
        }.jsify());
    final amount = {
      'currency': order.currencyCode,
      'value': order.amount.toString()
    };
    final request = {
      'supportedMethods': ['apple_pay'],
      'supportedNetworks': _networks,
      'displayItems': [
        {'label': order.label, 'amount': amount}
      ],
      'total': {'label': order.merchantName, 'amount': amount},
    }.jsify();
    return _page.invoke<void>(
        PaymentMethod.applePay, api, 'setupPaymentRequest', (value, _, __) {
      final result = _object(value);
      if (!_flag(result, 'browserSupportPaymentRequest') ||
          !_flag(result, 'canMakePaymentWithActiveCard')) {
        throw const TapPayException(TapPayError.unavailable);
      }
    }, request: request);
  }

  web.HTMLDivElement _host(Object raw) {
    try {
      final obj = raw as JSAny;
      if (obj.isA<web.HTMLDivElement>()) {
        final host = obj as web.HTMLDivElement;
        if (host.isConnected &&
            host.ownerDocument == web.document &&
            !host.hasChildNodes()) {
          return host;
        }
      }
    } catch (_) {
      // Other Dart objects, including raw input strings, are never forwarded.
    }
    throw const TapPayException(TapPayError.invalidInput);
  }

  /// Binds the host application's three empty, connected divs in place.
  /// Keep these nodes stable while editing. Reuse the same controller across
  /// rebuilds. Detach before replacing the nodes, which clears the card input.
  Future<void> attach(
      WebCardFields fields, void Function(CardStatus) onUpdate) async {
    if (_disposed) throw const TapPayException(TapPayError.disposed);
    if (_attachment != null ||
        _page.pending.contains(PaymentMethod.creditCard)) {
      throw const TapPayException(TapPayError.busy);
    }
    final hosts =
        [fields.number, fields.expiry, fields.ccv].map(_host).toList();
    if (hosts.toSet().length != 3) {
      throw const TapPayException(TapPayError.invalidInput);
    }
    _hosts.addAll(hosts);
    final binding = _attachment = Object();
    _onUpdate = onUpdate;
    void update(JSObject data) {
      if (_attachment != binding) return;
      final status = _object(_property(data, 'status'));
      int code(String key) => _number(_property(status, key)) ?? 1;
      _onUpdate?.call(CardStatus(
          number: code('number'),
          expiry: code('expiry'),
          ccv: code('ccv'),
          canGetPrime: _flag(data, 'canGetPrime')));
    }

    try {
      final card = _page.module('card');
      try {
        card.callMethod<JSAny?>(
            'setup'.toJS,
            {
              'fields': {
                'number': {'element': hosts[0]},
                'expirationDate': {'element': hosts[1]},
                'ccv': {'element': hosts[2]},
              }
            }.jsify());
      } finally {
        // Keep references only to the children inserted by TPDirect.
        for (final host in hosts) {
          for (var i = 0; i < host.children.length; i++) {
            _frames.add(host.children.item(i)!);
          }
        }
      }
      card.callMethod<JSAny?>('onUpdate'.toJS, update.toJS);
    } catch (_) {
      detach();
      throw const TapPayException(TapPayError.providerFailure);
    }
  }

  /// Invalidate stale status callbacks and remove only provider-added nodes.
  /// Once detached, the host can pass the same empty divs to attach again.
  void detach() {
    _attachment = null;
    _onUpdate = null;
    for (final frame in _frames) {
      if (_hosts.contains(frame.parentElement)) frame.remove();
    }
    _frames.clear();
    _hosts.clear();
  }

  bool get _connected =>
      _attachment != null &&
      _hosts.every((host) => host.isConnected) &&
      _frames.every(
          (frame) => frame.isConnected && _hosts.contains(frame.parentElement));

  /// Wallet calls must start directly in the host button's activation handler.
  /// The Web SDK closes its own authorization sheet. The host still needs
  /// confirmation from its payment backend before marking an order as paid.
  Future<ProviderToken> getPrime(PaymentMethod method) {
    if (_disposed) throw const TapPayException(TapPayError.disposed);
    final module = switch (method) {
      PaymentMethod.creditCard => 'card',
      PaymentMethod.applePay => 'paymentRequestApi',
      PaymentMethod.googlePay => 'googlePay',
    };
    final binding = _attachment;
    if (method == PaymentMethod.creditCard && !_connected) {
      throw const TapPayException(TapPayError.invalidInput);
    }
    return _page.invoke(method, _page.module(module), 'getPrime',
        (first, second, third) {
      if (_disposed) throw const TapPayException(TapPayError.disposed);
      if (binding != _attachment || (binding != null && !_connected)) {
        throw const TapPayException(TapPayError.cancelled);
      }
      final google = method == PaymentMethod.googlePay;
      if (google && first != null) throw _failure(_object(first));
      // 5.27.0 may omit the optional third Google Pay callback argument.
      final response = _object(google ? third : first);
      final status = _property(response, 'status');
      if ((!google || status != null) && _number(status) != 0) {
        throw _failure(response);
      }
      final card = _object(_property(response, 'card'));
      final info = _object(_property(response, 'card_info'));
      final source = method == PaymentMethod.creditCard ? card : response;
      final prime = _string(google ? second : _property(source, 'prime'));
      if (prime == null) {
        throw const TapPayException(TapPayError.providerFailure);
      }
      final last = _string(_property(card ?? info, 'lastfour'));
      String? device;
      try {
        device = _string(_page.sdk.callMethod<JSAny?>('getDeviceId'.toJS));
      } catch (_) {
        // Optional risk metadata must not invalidate an issued token.
      }
      return ProviderToken(prime,
          cardLastFour: last != null && RegExp(r'^[0-9]{4}$').hasMatch(last)
              ? last
              : null,
          deviceId: device);
    });
  }

  void dispose() {
    _disposed = true;
    detach();
  }
}

TapPayException _failure(JSObject? result) {
  final original = _object(_property(result, 'originalError')) ?? result;
  final cancelled = _string(_property(original, 'type')) == 'cancel' ||
      _string(_property(original, 'name')) == 'AbortError' ||
      _string(_property(original, 'statusCode')) == 'CANCELED';
  return TapPayException(
      cancelled ? TapPayError.cancelled : TapPayError.providerFailure,
      status: _number(_property(result, 'status')));
}
