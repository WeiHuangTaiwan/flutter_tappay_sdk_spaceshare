import 'package:flutter/foundation.dart';

import 'flutter_tappay_sdk_spaceshare_platform_interface.dart';
import 'models/tappay_init_result.dart';
import 'models/tappay_prime.dart';
import 'models/tappay_sdk_common_result.dart';
import 'tappay/auth_methods.dart';
import 'tappay/card_type.dart';
import 'tappay/cart_item.dart';

import 'models/cardholder_prime_result.dart';
import 'models/tappay_cardholder.dart';

export 'models/cardholder_prime_result.dart';
export 'models/tappay_cardholder.dart';
export 'models/tappay_init_result.dart';
export 'models/tappay_prime.dart';
export 'models/tappay_sdk_common_result.dart';
export 'tappay/auth_methods.dart';
export 'tappay/card_type.dart';
export 'tappay/cart_item.dart';
export 'tappay_web_fields.dart';

class FlutterTapPaySdk {
  /// Version reported by the platform SDK, when available.
  Future<String?> get tapPaySdkVersion {
    return FlutterTapPaySdkPlatform.instance.tapPaySdkVersion;
  }

  /// Initialize TapPay before using native card or wallet methods.
  /// Use the client [appId] and [appKey] for the selected environment.
  /// The Web fields controller handles its own initialization.
  Future<TapPayInitResult?> initTapPay({
    required int appId,
    required String appKey,
    bool isSandbox = false,
  }) {
    return FlutterTapPaySdkPlatform.instance.initTapPay(
      appId: appId,
      appKey: appKey,
      isSandbox: isSandbox,
    );
  }

  /// Validate a native card. On Web, read [TapPayWebFieldsController.status].
  Future<bool> isCardValid({
    required String cardNumber,
    required String dueMonth,
    required String dueYear,
    required String cvv,
  }) {
    return FlutterTapPaySdkPlatform.instance.isCardValid(
      cardNumber: cardNumber,
      dueMonth: dueMonth,
      dueYear: dueYear,
      cvv: cvv,
    );
  }

  /// Tokenize a native card using two-digit [dueMonth] and [dueYear].
  /// On Web use [TapPayWebFieldsController.getPrime].
  Future<TapPayPrime?> getCardPrime({
    required String cardNumber,
    required String dueMonth,
    required String dueYear,
    required String cvv,
    bool isSandbox = false,
    TapPayCardholder? cardholder,
  }) {
    return FlutterTapPaySdkPlatform.instance.getCardPrime(
      cardNumber: cardNumber,
      dueMonth: dueMonth,
      dueYear: dueYear,
      cvv: cvv,
      isSandbox: isSandbox,
      cardholder: cardholder?.toMap(),
    );
  }

  /// Check Google Pay availability on Android after [initTapPay].
  /// TapPay Android 3.9.1 supports a shipping address request only.
  /// [isShippingAddressRequired] takes precedence over the legacy flag.
  Future<TapPaySdkCommonResult?> initGooglePay({
    required String merchantName,
    List<TapPayCardAuthMethod>? allowedAuthMethods =
        kDefaultTapPayAllowedCardAuthMethods,
    List<TapPayCardType>? allowedCardTypes = kDefaultTapPayAllowedCardTypes,
    bool? isPhoneNumberRequired = false,
    bool? isEmailRequired = false,
    bool? isShippingAddressRequired,
    @Deprecated(
        'Use isShippingAddressRequired. Android requests a shipping address.')
    bool? isBillingAddressRequired = false,
  }) {
    return FlutterTapPaySdkPlatform.instance.initGooglePay(
        merchantName: merchantName,
        allowedAuthMethods: allowedAuthMethods,
        allowedCardTypes: allowedCardTypes,
        isPhoneNumberRequired: isPhoneNumberRequired,
        isEmailRequired: isEmailRequired,
        // Keep the existing method-channel key for older platform implementations.
        isBillingAddressRequired:
            isShippingAddressRequired ?? isBillingAddressRequired);
  }

  /// Open the Android payment sheet for a positive [price] after [initGooglePay].
  /// A successful response contains a prime for the payment backend.
  Future<TapPayPrime?> requestGooglePay({
    required double price,
    String currencyCode = 'TWD',
  }) {
    return FlutterTapPaySdkPlatform.instance.requestGooglePay(
      price: price,
      currencyCode: currencyCode,
    );
  }

  /// Check Apple Pay availability on iOS. [merchantId] is the Apple
  /// Merchant ID enabled in the host application's signing entitlements.
  Future<TapPaySdkCommonResult?> initApplePay({
    required String merchantId,
    required String merchantName,
    List<TapPayCardType>? allowedCardTypes = kDefaultTapPayAllowedCardTypes,
    bool? isConsumerNameRequired = false,
    bool? isPhoneNumberRequired = false,
    bool? isEmailRequired = false,
    bool? isBillingAddressRequired = false,
  }) {
    return FlutterTapPaySdkPlatform.instance.initApplePay(
      merchantId: merchantId,
      merchantName: merchantName,
      allowedCardTypes: allowedCardTypes,
      isConsumerNameRequired: isConsumerNameRequired,
      isPhoneNumberRequired: isPhoneNumberRequired,
      isEmailRequired: isEmailRequired,
      isBillingAddressRequired: isBillingAddressRequired,
    );
  }

  /// Present the iOS payment sheet after [initApplePay].
  /// Supply line items with a positive total. After receiving a prime,
  /// call [applePayResult] with the outcome from the payment backend.
  Future<TapPayPrime?> requestApplePay({
    required List<CartItem> cartItems,
    String currencyCode = 'TWD',
    String countryCode = 'TW',
  }) {
    return FlutterTapPaySdkPlatform.instance.requestApplePay(
      cartItems: cartItems,
      currencyCode: currencyCode,
      countryCode: countryCode,
    );
  }

  /// Complete the pending Apple Pay sheet with the server's decision.
  /// Report false when payment could not be confirmed.
  Future<TapPaySdkCommonResult?> applePayResult({required bool result}) {
    return FlutterTapPaySdkPlatform.instance.applePayResult(result: result);
  }

  /// Setup Web TapPay SDK (TPDirect.setupSDK)
  ///
  /// [serverType] is 'sandbox' or 'production'
  static Future<void> setupWebSDK({
    required int appId,
    required String appKey,
    required String serverType,
  }) {
    return FlutterTapPaySdkPlatform.instance.setupSDK(
      appId: appId,
      appKey: appKey,
      serverType: serverType,
    );
  }

  /// Call TPDirect.card.getPrime() in Web
  static Future<String> getWebPrime() =>
      FlutterTapPaySdkPlatform.instance.getPrime();

  /// Call TPDirect.getDeviceId() in Web
  static Future<String> getWebDeviceId() {
    return FlutterTapPaySdkPlatform.instance.getDeviceId();
  }

  /// On Web, use already-mounted TapPay Fields. Raw card parameters are
  /// supported only on Android and iOS.
  static Future<String> getUniversalPrime({
    required int appId,
    required String appKey,
    bool isSandbox = false,
    String? cardNumber,
    String? dueMonth,
    String? dueYear,
    String? cvv,
  }) async {
    final inputs = [cardNumber, dueMonth, dueYear, cvv];
    if (kIsWeb) {
      if (inputs.any((value) => value != null && value.isNotEmpty)) {
        throw ArgumentError('Use TapPay hosted fields for card entry on Web.');
      }
      await setupWebSDK(
        appId: appId,
        appKey: appKey,
        serverType: isSandbox ? 'sandbox' : 'production',
      );
      return getWebPrime();
    }
    if (inputs.any((value) => value == null || value.isEmpty)) {
      throw ArgumentError('Missing native card information.');
    }
    final platform = FlutterTapPaySdkPlatform.instance;
    final init = await platform.initTapPay(
      appId: appId,
      appKey: appKey,
      isSandbox: isSandbox,
    );
    if (init?.success != true) {
      throw StateError('TapPay initialization failed.');
    }
    final result = await platform.getCardPrime(
      cardNumber: cardNumber!,
      dueMonth: dueMonth!,
      dueYear: dueYear!,
      cvv: cvv!,
      isSandbox: isSandbox,
    );
    if (result?.success != true || result?.prime?.isNotEmpty != true) {
      throw StateError('Could not obtain a card prime.');
    }
    return result!.prime!;
  }

  /// Legacy bridge for independently configured TapPay cardholder fields.
  /// Native implementations return an unsupported result without card data.
  Future<CardholderPrimeResult?> getCardholderInfoPrime({
    required int appId,
    required String appKey,
    bool isSandbox = false,
  }) async {
    if (kIsWeb) {
      await setupWebSDK(
        appId: appId,
        appKey: appKey,
        serverType: isSandbox ? 'sandbox' : 'production',
      );
      return FlutterTapPaySdkPlatform.instance.getCardholderInfoPrime();
    } else {
      final initRes = await FlutterTapPaySdkPlatform.instance.initTapPay(
        appId: appId,
        appKey: appKey,
        isSandbox: isSandbox,
      );
      if (initRes?.success != true) {
        return CardholderPrimeResult(
          success: false,
          message: initRes?.message,
        );
      }

      return FlutterTapPaySdkPlatform.instance.getCardholderInfoPrime();
    }
  }
}
