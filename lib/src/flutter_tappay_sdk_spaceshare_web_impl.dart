import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'web_fields_types.dart';

@JS('TPDirect')
external JSObject? get _tpDirect;

class FlutterTappaySdkWebImpl {
  static const _url = 'https://js.tappaysdk.com/sdk/tpdirect/v5.27.0';
  static const _integrity =
      'sha256-Y5DT7PyroMWbvhccTEqrBQ5j4F4Lmf7mkRi6OdK6evM=';
  static Future<void>? _loading;
  static bool _requestPending = false;

  JSObject get _sdk => _tpDirect ?? (throw StateError('TapPay is not loaded.'));
  JSObject get card => _sdk.getProperty<JSObject>('card'.toJS);

  Future<void> ensureLoaded() async {
    if (_tpDirect != null) return;
    final loading = _loading ??= _loadScript();
    try {
      await loading;
    } finally {
      if (identical(loading, _loading)) _loading = null;
    }
  }

  Future<void> _loadScript() async {
    // Respect a host-managed script, including one still loading. Never
    // inject two versions of the singleton into the same checkout.
    final existing = web.document.querySelector(
      'script[src^="https://js.tappaysdk.com/sdk/tpdirect/"]',
    );
    web.HTMLScriptElement? owned;
    if (existing == null) {
      owned = web.HTMLScriptElement()
        ..src = _url
        ..integrity = _integrity
        ..crossOrigin = 'anonymous';
      web.document.head!.appendChild(owned);
    }
    for (var i = 0; i < 100; i++) {
      if (_tpDirect != null) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    owned?.remove();
    throw StateError('Unable to load the TapPay Web SDK.');
  }

  Future<void> setupSDK({
    required int appId,
    required String appKey,
    required String serverType,
  }) async {
    if (appId <= 0 ||
        appKey.trim().isEmpty ||
        (serverType != 'sandbox' && serverType != 'production')) {
      throw ArgumentError('Invalid TapPay configuration.');
    }
    await ensureLoaded();
    _sdk.callMethod<JSAny?>(
      'setupSDK'.toJS,
      appId.toJS,
      appKey.toJS,
      serverType.toJS,
    );
  }

  Future<String?> sdkVersion() async {
    final version = _sdk.getProperty<JSAny?>('version'.toJS)?.dartify();
    return version?.toString();
  }

  Future<String> getDeviceId() async {
    final result = _sdk.callMethod<JSAny?>('getDeviceId'.toJS);
    return result != null && result.isA<JSString>()
        ? (result as JSString).toDart
        : '';
  }

  Future<Map<String, dynamic>> getTappayFieldsStatus() async {
    final result =
        card.callMethod<JSAny?>('getTappayFieldsStatus'.toJS)?.dartify();
    return _asStringMap(result);
  }

  /// Only project the documented, public fields out of the JS callback.
  /// Never import the whole card response into application state.
  Future<TapPayWebPrimeResult> getPrime({bool includeDeviceId = false}) async {
    if (_requestPending) {
      throw StateError('A TapPay prime request is already in progress.');
    }
    _requestPending = true;
    try {
      final completer = Completer<TapPayWebPrimeResult>();
      void complete(JSObject? response) {
        if (completer.isCompleted) return;
        try {
          final status =
              response?.getProperty<JSAny?>('status'.toJS)?.dartify();
          final info = response?.getProperty<JSObject?>('card'.toJS);
          final prime =
              info?.getProperty<JSString?>('prime'.toJS)?.toDart.trim();
          if (status != 0 || prime == null || prime.isEmpty) {
            throw TapPayWebPrimeException('TapPay could not create a prime.',
                status: status is int ? status : null);
          }
          final digits = info?.getProperty<JSAny?>('lastfour'.toJS);
          final lastFour = digits != null && digits.isA<JSString>()
              ? (digits as JSString).toDart
              : '';
          completer.complete(TapPayWebPrimeResult(
            prime: prime,
            cardLastFour:
                RegExp(r'^[0-9]{4}$').hasMatch(lastFour) ? lastFour : '',
          ));
        } on TapPayWebPrimeException catch (error) {
          completer.completeError(error);
        } catch (_) {
          completer.completeError(
              TapPayWebPrimeException('Invalid TapPay response.'));
        }
      }

      try {
        card.callMethod<JSAny?>('getPrime'.toJS, complete.toJS);
      } catch (_) {
        if (!completer.isCompleted) {
          throw TapPayWebPrimeException('Could not request a TapPay prime.');
        }
      }
      final result =
          await completer.future.timeout(const Duration(seconds: 30));
      if (!includeDeviceId) return result;
      try {
        final id = await getDeviceId().timeout(const Duration(seconds: 2));
        return TapPayWebPrimeResult(
          prime: result.prime,
          cardLastFour: result.cardLastFour,
          deviceId: id.trim(),
        );
      } catch (_) {
        return result;
      }
    } finally {
      _requestPending = false;
    }
  }

  Future<Map<String, dynamic>> getCardholderPrime() {
    final cardholder = _sdk.getProperty<JSObject>('cardholder'.toJS);
    return _errorFirstCallbackResult((callback) {
      cardholder.callMethod<JSAny?>('getPrime'.toJS, callback);
    });
  }

  Future<Map<String, dynamic>> _errorFirstCallbackResult(
    void Function(JSFunction callback) invoke,
  ) {
    final completer = Completer<Map<String, dynamic>>();

    final callback = ((JSAny? error, JSAny? result) {
      if (completer.isCompleted) {
        return;
      }

      if (error != null) {
        final errorMap = _asStringMap(error.dartify());
        if (errorMap.isNotEmpty) {
          completer.complete({
            'success': false,
            ...errorMap,
          });
          return;
        }
      }

      completer.complete(_asStringMap(result?.dartify()));
    }).toJS;

    invoke(callback);
    return completer.future;
  }

  Map<String, dynamic> _asStringMap(Object? value) {
    if (value is Map) {
      return value.map((key, value) => MapEntry(key.toString(), value));
    }
    return <String, dynamic>{};
  }
}
