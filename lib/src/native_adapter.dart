import 'package:flutter/services.dart';

import 'types.dart';

/// The only native method-channel boundary. Never forward an exception or a
/// provider's free-form message, as they can contain payment information.
abstract final class NativeAdapter {
  static const _channel = MethodChannel('flutter_tappay_sdk_spaceshare');

  static Future<Map<Object?, Object?>> _call(
      String name, Map<String, Object> arguments) async {
    final response =
        await _channel.invokeMethod<Map<Object?, Object?>>(name, arguments);
    if (response?['success'] != true) {
      final error = TapPayError.values.firstWhere(
        (e) => e.name == response?['code'],
        orElse: () => TapPayError.providerFailure,
      );
      final status = response?['status'];
      throw TapPayException(error, status: status is int ? status : null);
    }
    return response!;
  }

  static Future<void> prepare(
      TapPayConfig config, PaymentMethod method, WalletOrder? order) async {
    await _call('initPayment', {
      'appId': config.appId,
      'appKey': config.appKey,
      'isSandbox': config.isSandbox,
    });
    if (order == null) return;
    final apple = method == PaymentMethod.applePay;
    await _call(apple ? 'initApplePay' : 'initGooglePay', {
      'merchantName': order.merchantName,
      'cardTypes': ['visa', 'masterCard', 'jcb', 'amex'],
      if (apple) 'merchantId': order.merchantId,
      if (!apple) 'authMethods': ['panOnly', 'cryptogram3DS'],
    });
  }

  static Map<String, Object> _input(CardInput input) => {
        'cardNumber': input.cardNumber,
        'mm': input.dueMonth,
        'yy': input.dueYear,
        'cvv': input.cvv,
      };

  static Future<bool> validate(CardInput input) async =>
      await _channel.invokeMethod<bool>('isValidCard', _input(input)) == true;

  static Future<ProviderToken> getPrime(PaymentMethod method, String attempt,
      WalletOrder? order, CardInput? input) async {
    final response = switch (method) {
      PaymentMethod.creditCard =>
        await _call('getPrimeByCardInfo', _input(input!)),
      PaymentMethod.applePay => await _call('requestApplePay', {
          'attemptId': attempt,
          'countryCode': order!.countryCode,
          'currencyCode': order.currencyCode,
          'cartItems': [
            {'name': order.label, 'price': order.amount}
          ],
        }),
      PaymentMethod.googlePay => await _call('requestGooglePay', {
          'price': order!.amount,
          'currencyCode': order.currencyCode,
        }),
    };
    if (method == PaymentMethod.applePay && response['attemptId'] != attempt) {
      throw const TapPayException(TapPayError.providerFailure);
    }
    final token = response['prime'];
    if (token is! String || token.trim().isEmpty) {
      throw const TapPayException(TapPayError.providerFailure);
    }
    final lastFour = response['cardLastFour'];
    final deviceId = response['deviceId'];
    return ProviderToken(
      token.trim(),
      cardLastFour:
          lastFour is String && RegExp(r'^[0-9]{4}$').hasMatch(lastFour)
              ? lastFour
              : null,
      deviceId: deviceId is String && deviceId.trim().isNotEmpty
          ? deviceId.trim()
          : null,
    );
  }

  static Future<void> finishApple(String id, bool? paid) async {
    await _call(paid == null ? 'cancelApplePay' : 'applePayResult', {
      'attemptId': id,
      if (paid != null) 'result': paid,
    });
  }
}
