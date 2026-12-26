import 'package:flutter_web_plugins/flutter_web_plugins.dart';

import 'flutter_tappay_sdk_spaceshare_platform_interface.dart';
import 'models/cardholder_prime_result.dart';
import 'models/tappay_init_result.dart';
import 'models/tappay_prime.dart';
import 'models/tappay_sdk_common_result.dart';
import 'src/flutter_tappay_sdk_spaceshare_web_impl.dart';
import 'src/web_fields_types.dart';
import 'tappay/auth_methods.dart';
import 'tappay/card_type.dart';
import 'tappay/cart_item.dart';

/// Web implementation of the FlutterTapPaySdk platform interface.
class FlutterTapPaySdkWeb extends FlutterTapPaySdkPlatform {
  static void registerWith(Registrar registrar) {
    FlutterTapPaySdkPlatform.instance = FlutterTapPaySdkWeb();
  }

  final FlutterTappaySdkWebImpl _impl = FlutterTappaySdkWebImpl();

  @override
  Future<String?> get tapPaySdkVersion async {
    try {
      return await _impl.sdkVersion();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<TapPayInitResult?> initTapPay({
    required int appId,
    required String appKey,
    bool isSandbox = false,
  }) async {
    try {
      await setupSDK(
        appId: appId,
        appKey: appKey,
        serverType: isSandbox ? 'sandbox' : 'production',
      );
      return TapPayInitResult(success: true);
    } catch (e) {
      return TapPayInitResult(success: false, message: e.toString());
    }
  }

  @override
  Future<bool> isCardValid({
    required String cardNumber,
    required String dueMonth,
    required String dueYear,
    required String cvv,
  }) async {
    final status = await _guard(_impl.getTappayFieldsStatus);
    return status?['canGetPrime'] == true;
  }

  @override
  Future<TapPayPrime?> getCardPrime({
    required String cardNumber,
    required String dueMonth,
    required String dueYear,
    required String cvv,
    bool isSandbox = false,
    Map<String, dynamic>? cardholder,
  }) async {
    if ([cardNumber, dueMonth, dueYear, cvv].any((value) => value.isNotEmpty)) {
      return TapPayPrime(
        success: false,
        message: 'Use TapPay hosted fields for card entry on Web.',
      );
    }
    try {
      return TapPayPrime(success: true, status: 0, prime: await getPrime());
    } on TapPayWebPrimeException catch (failure) {
      return TapPayPrime(
          success: false, status: failure.status, message: failure.message);
    } catch (_) {
      return TapPayPrime(
          success: false, message: 'TapPay Fields are not ready.');
    }
  }

  @override
  Future<TapPaySdkCommonResult?> initGooglePay({
    required String merchantName,
    List<TapPayCardAuthMethod>? allowedAuthMethods,
    List<TapPayCardType>? allowedCardTypes,
    bool? isPhoneNumberRequired = false,
    bool? isEmailRequired = false,
    bool? isBillingAddressRequired = false,
  }) async {
    return TapPaySdkCommonResult(
      success: false,
      message: 'Google Pay on web uses the TapPay JS button flow.',
    );
  }

  @override
  Future<TapPayPrime?> requestGooglePay({
    required double price,
    required String currencyCode,
  }) async {
    return TapPayPrime(
      success: false,
      message: 'Google Pay on web uses the TapPay JS button flow.',
    );
  }

  @override
  Future<TapPaySdkCommonResult?> initApplePay({
    required String merchantId,
    required String merchantName,
    List<TapPayCardType>? allowedCardTypes,
    bool? isConsumerNameRequired = false,
    bool? isPhoneNumberRequired = false,
    bool? isEmailRequired = false,
    bool? isBillingAddressRequired = false,
  }) async {
    return TapPaySdkCommonResult(
      success: false,
      message: 'Apple Pay on web uses TapPay Payment Request API.',
    );
  }

  @override
  Future<TapPayPrime?> requestApplePay({
    required List<CartItem> cartItems,
    required String currencyCode,
    required String countryCode,
  }) async {
    return TapPayPrime(
      success: false,
      message: 'Apple Pay on web uses TapPay Payment Request API.',
    );
  }

  @override
  Future<TapPaySdkCommonResult?> applePayResult({required bool result}) async {
    return TapPaySdkCommonResult(
      success: false,
      message: 'applePayResult is only available on native iOS.',
    );
  }

  @override
  Future<void> setupSDK({
    required int appId,
    required String appKey,
    required String serverType,
  }) {
    return _impl.setupSDK(
      appId: appId,
      appKey: appKey,
      serverType: serverType,
    );
  }

  @override
  Future<String> getDeviceId() => _impl.getDeviceId();

  @override
  Future<String> getPrime() async => (await _impl.getPrime()).prime;

  @override
  Future<CardholderPrimeResult?> getCardholderInfoPrime() async {
    try {
      final result = await _impl.getCardholderPrime();
      return CardholderPrimeResult.fromMap(_normaliseCardholderResult(result));
    } catch (e) {
      return CardholderPrimeResult(success: false, message: e.toString());
    }
  }

  Future<T?> _guard<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _normaliseCardholderResult(Map<String, dynamic> result) {
    final status = _toInt(result['status']);
    return {
      ...result,
      'success': result['success'] as bool? ?? status == 0,
      'status': status,
      'message': result['msg'] ?? result['message'],
      'prime': result['prime'],
    };
  }

  int? _toInt(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value);
    }
    return null;
  }
}
