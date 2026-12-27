import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'native_adapter.dart';
import 'types.dart';
import 'web_stub.dart' if (dart.library.js_interop) 'web_adapter.dart';

Future<T> _safe<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on TapPayException {
    rethrow;
  } on TimeoutException {
    throw const TapPayException(TapPayError.timedOut);
  } on MissingPluginException {
    throw const TapPayException(TapPayError.unsupportedPlatform);
  } catch (_) {
    throw const TapPayException(TapPayError.providerFailure);
  }
}

// TapPay's runtime and wallet callbacks are shared. Keep one owner per method
// with a single active client configuration. Each adapter guards late replies.
abstract base class _Controller {
  _Controller(this._config, this._method);
  final TapPayConfig _config;
  final PaymentMethod _method;
  final _web = WebAdapter();
  static final _owners = <PaymentMethod, _Controller>{};
  static bool _busy = false;
  static final _random = Random.secure();
  static String _newId() => List.generate(
      16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  bool _prepared = false;
  bool _disposed = false;
  WalletOrder? _order;
  String? _appleAttempt;
  DateTime? _deadline;

  bool get isAvailable => !_disposed && _prepared;

  bool get _supported {
    if (kIsWeb) return true;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => _method != PaymentMethod.applePay,
      TargetPlatform.iOS => _method != PaymentMethod.googlePay,
      _ => false,
    };
  }

  void _check({bool ready = true}) {
    if (_disposed) throw const TapPayException(TapPayError.disposed);
    if (!_supported) {
      throw const TapPayException(TapPayError.unsupportedPlatform);
    }
    if (ready && !_prepared) {
      throw const TapPayException(TapPayError.unavailable);
    }
  }

  void _requireIdleSheet() {
    if (_appleAttempt == null) return;
    if (_deadline == null || DateTime.now().isBefore(_deadline!)) {
      throw const TapPayException(TapPayError.busy);
    }
    // The native handler also closes expired sheets independently.
    _appleAttempt = null;
  }

  Future<T> _run<T>(Future<T> Function() operation, {bool ready = true}) async {
    _check(ready: ready);
    if (_busy) throw const TapPayException(TapPayError.busy);
    _busy = true;
    try {
      final result = await _safe(operation);
      _check(ready: false);
      return result;
    } finally {
      _busy = false;
    }
  }

  Future<void> _prepare(WalletOrder? order) => _run(() async {
        _requireIdleSheet();
        final owner = _owners[_method];
        if (owner != null && owner != this) {
          throw const TapPayException(TapPayError.busy);
        }
        for (final other in _owners.values) {
          final existing = other._config;
          if (existing.appId != _config.appId ||
              existing.appKey != _config.appKey ||
              existing.isSandbox != _config.isSandbox) {
            throw const TapPayException(TapPayError.invalidConfiguration);
          }
        }
        _prepared = false;
        _order = null;
        if (_config.appId < 1 ||
            _config.appId > 0x7fffffff ||
            _config.appKey.trim().isEmpty) {
          throw const TapPayException(TapPayError.invalidConfiguration);
        }
        if ((kIsWeb || order != null) && !_config.allowProviderUI) {
          throw const TapPayException(TapPayError.unavailable);
        }
        if (order != null) {
          if (order.merchantName.trim().isEmpty ||
              ((_method == PaymentMethod.applePay ||
                      (kIsWeb && !_config.isSandbox)) &&
                  order.merchantId.trim().isEmpty)) {
            throw const TapPayException(TapPayError.invalidConfiguration);
          }
          if (!order.amount.isFinite ||
              order.amount <= 0 ||
              order.label.trim().isEmpty ||
              !RegExp(r'^[A-Z]{3}$').hasMatch(order.currencyCode) ||
              !RegExp(r'^[A-Z]{2}$').hasMatch(order.countryCode)) {
            throw const TapPayException(TapPayError.invalidInput);
          }
        }
        if (kIsWeb) {
          await _web
              .prepare(_config, _method, order)
              .timeout(const Duration(seconds: 30));
        } else {
          await NativeAdapter.prepare(_config, _method, order);
        }
        _check(ready: false);
        _owners[_method] = this;
        _order = order;
        _prepared = true;
      }, ready: false);

  Future<TapPayPrime> _tokenize([CardInput? input, NativeFormBinding? form]) =>
      _run(() async {
        _requireIdleSheet();
        final id = _newId();
        final apple = !kIsWeb && _method == PaymentMethod.applePay;
        if (apple) {
          _deadline = null;
          _appleAttempt = id;
        }
        try {
          // Invoke synchronously from the host's click. Do not insert an await
          // before calling a Web wallet or browser activation can be lost.
          final token = await (kIsWeb
              ? _web.getPrime(_method).timeout(const Duration(seconds: 30))
              : NativeAdapter.getPrime(_method, id, _order, input, form));
          _check();
          if (token.prime.trim().isEmpty) {
            throw const TapPayException(TapPayError.providerFailure);
          }
          if (apple) {
            _deadline = DateTime.now().add(const Duration(seconds: 90));
          }
          return TapPayPrime._(
            prime: token.prime.trim(),
            attemptId: id,
            method: _method,
            cardLastFour: token.cardLastFour,
            deviceId: token.deviceId,
            applePayCompletion: apple
                ? ApplePayCompletion._((paid) => _report(id, paid))
                : null,
          );
        } catch (_) {
          if (apple && _appleAttempt == id) _appleAttempt = null;
          rethrow;
        }
      });

  Future<void> _report(String id, bool paid) async {
    _check();
    if (_appleAttempt != id) {
      throw const TapPayException(TapPayError.invalidInput);
    }
    final expired = !DateTime.now().isBefore(_deadline!);
    _appleAttempt = null;
    if (expired) throw const TapPayException(TapPayError.timedOut);
    await _safe(() => NativeAdapter.finishApple(id, paid));
  }

  /// Invalidate this controller and any outstanding Apple Pay handle.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _prepared = false;
    _order = null;
    if (_owners[_method] == this) _owners.remove(_method);
    if (kIsWeb) _web.dispose();
    final pending = _appleAttempt;
    _appleAttempt = null;
    if (pending != null) {
      try {
        await NativeAdapter.finishApple(pending, null);
      } catch (_) {
        // The sheet may have closed independently. Its handle is invalid.
      }
    }
  }
}

final class CreditCardController extends _Controller {
  CreditCardController(TapPayConfig config, {this.onStatusChanged})
      : super(config, PaymentMethod.creditCard);

  /// The host app uses this type to create an empty native platform view.
  static const nativeFormViewType = 'flutter_tappay_sdk_spaceshare/tpd_form';

  final void Function(CardStatus)? onStatusChanged;
  CardStatus _status = const CardStatus();
  int _generation = 0;
  NativeFormBinding? _form;
  Future<void>? _removal;

  /// Validation state for attached Web fields or a native TapPay form.
  /// Use validate(input) for direct native card entry.
  CardStatus get status => _status;
  bool get canGetPrime => isAvailable && _status.canGetPrime;

  Future<void> prepare() async {
    try {
      await _prepare(null);
    } finally {
      if (!isAvailable && _form != null) detach();
    }
  }

  /// Explicitly mount TapPay's native form in the host's platform view.
  /// Pass the ID received by the host's onPlatformViewCreated callback.
  /// Call detach() before replacing an existing form.
  Future<void> attachNativeForm(int viewId) => _run(() async {
        if (kIsWeb) {
          throw const TapPayException(TapPayError.unsupportedPlatform);
        }
        if (!_config.allowProviderUI) {
          throw const TapPayException(TapPayError.unavailable);
        }
        if (viewId < 0 || viewId > 0x7fffffff) {
          throw const TapPayException(TapPayError.invalidInput);
        }
        if (_form != null) throw const TapPayException(TapPayError.busy);
        final form = NativeFormBinding(viewId, _Controller._newId());
        _form = form;
        try {
          await NativeAdapter.attachForm(form, (status) {
            if (_form != form) return;
            _status = status;
            onStatusChanged?.call(status);
          }, () {
            if (_form != form) return;
            _form = null;
            _generation++;
            _status = const CardStatus();
            onStatusChanged?.call(_status);
          });
          if (_form != form) throw const TapPayException(TapPayError.cancelled);
        } catch (_) {
          if (_form == form) detach();
          rethrow;
        }
      });

  /// The caller owns the three HTML elements. Only TapPay receives Web data.
  Future<void> attach(WebCardFields fields) => _run(() async {
        if (!kIsWeb) {
          throw const TapPayException(TapPayError.unsupportedPlatform);
        }
        detach();
        final generation = _generation;
        await _web.attach(fields, (status) {
          if (_disposed || generation != _generation) return;
          _status = status;
          onStatusChanged?.call(status);
        });
        if (generation != _generation) {
          throw const TapPayException(TapPayError.cancelled);
        }
      });

  /// Invalidate all pending form updates immediately. Native messages are
  /// ordered on one channel, so the next attachment follows this removal.
  void detach() {
    _generation++;
    _status = const CardStatus();
    if (kIsWeb) _web.detach();
    final form = _form;
    _form = null;
    if (form != null) {
      _removal = NativeAdapter.detachForm(form).catchError((Object _) {
        // The native view or engine may already have been torn down.
      });
    }
  }

  Future<bool> validate(CardInput input) => _run(() async {
        if (kIsWeb || _form != null) {
          throw const TapPayException(TapPayError.invalidInput);
        }
        return NativeAdapter.validate(input);
      });

  /// Call with no arguments for either kind of hosted form. Pass card details
  /// only for direct native entry when no provider form is attached.
  Future<TapPayPrime> getPrime([CardInput? input]) async {
    _check();
    final form = _form;
    final hosted = kIsWeb || form != null;
    if (hosted ? input != null || !canGetPrime : input == null) {
      throw const TapPayException(TapPayError.invalidInput);
    }
    final generation = _generation;
    final result = await _tokenize(input, form);
    if (generation != _generation) {
      throw const TapPayException(TapPayError.cancelled);
    }
    return result;
  }

  @override
  Future<void> dispose() async {
    detach();
    await super.dispose();
    await _removal;
  }
}

abstract base class _WalletController extends _Controller {
  _WalletController(super.config, super.method);

  /// Prepare the final quote before the host enables its payment button.
  Future<void> prepare(WalletOrder order) => _prepare(order);

  /// Call directly from the user's payment action.
  Future<TapPayPrime> getPrime() => _tokenize();
}

final class ApplePayController extends _WalletController {
  ApplePayController(TapPayConfig config)
      : super(config, PaymentMethod.applePay);
}

final class GooglePayController extends _WalletController {
  GooglePayController(TapPayConfig config)
      : super(config, PaymentMethod.googlePay);
}

/// Only iOS Apple Pay requires a separate completion after tokenization.
final class ApplePayCompletion {
  ApplePayCompletion._(this._report);
  Future<void> Function(bool)? _report;

  /// Report the backend outcome once. A false outcome also closes the sheet.
  Future<void> complete({required bool paid}) async {
    final report = _report;
    if (report == null) throw const TapPayException(TapPayError.invalidInput);
    _report = null;
    await report(paid);
  }
}

/// A one-use token for the host's authenticated backend. Never proof of payment.
final class TapPayPrime {
  const TapPayPrime._({
    required this.prime,
    required this.method,
    required this.attemptId,
    this.cardLastFour,
    this.deviceId,
    this.applePayCompletion,
  });
  final String prime;
  final PaymentMethod method;
  final String attemptId;
  final String? cardLastFour;
  final String? deviceId;
  final ApplePayCompletion? applePayCompletion;

  @override
  String toString() => 'TapPayPrime(${method.name}, [redacted])';
}
