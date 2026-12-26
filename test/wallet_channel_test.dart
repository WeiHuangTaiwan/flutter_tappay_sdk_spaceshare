@TestOn('vm')
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('flutter_tappay_sdk_spaceshare');
  final sdk = FlutterTapPaySdk();
  final items = [CartItem(name: 'Item', price: 4.25)];
  final calls = <MethodCall>[];
  Map<String, Object>? failure;

  setUp(() {
    final original = debugDefaultTargetPlatformOverride;
    calls.clear();
    failure = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return failure ??
          {
            'success': true,
            if (call.method.startsWith('request')) 'prime': 'test-prime',
          };
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = original;
      messenger.setMockMethodCallHandler(channel, null);
    });
  });

  test('Android passes Google Pay options and amount to the wallet', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final init = await sdk.initGooglePay(
      merchantName: 'Demo',
      allowedAuthMethods: [TapPayCardAuthMethod.cryptogram3DS],
      allowedCardTypes: [TapPayCardType.americanExpress],
      isPhoneNumberRequired: true,
      isShippingAddressRequired: true,
    );
    expect(init?.success, isTrue);
    expect(calls.single.method, 'initGooglePay');
    expect(calls.single.arguments, {
      'merchantName': 'Demo',
      'authMethods': ['cryptogram3DS'],
      'cardTypes': ['amex'],
      'isPhoneNumberRequired': true,
      'isEmailRequired': false,
      'isBillingAddressRequired': true,
    });
    final reply = await sdk.requestGooglePay(price: 4.25, currencyCode: 'USD');
    expect(calls.last.method, 'requestGooglePay');
    expect(calls.last.arguments, {'price': 4.25, 'currencyCode': 'USD'});
    expect(reply?.success, isTrue);
    expect(reply?.prime, 'test-prime');
  });

  for (final approved in [false, true]) {
    test('iOS reports the backend outcome ($approved) only after a prime',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final init = await sdk.initApplePay(
        merchantId: 'merchant.invalid.demo',
        merchantName: 'Demo',
        allowedCardTypes: [TapPayCardType.masterCard],
        isConsumerNameRequired: true,
        isEmailRequired: true,
      );
      expect(init?.success, isTrue);
      expect(calls.single.method, 'initApplePay');
      expect(calls.single.arguments, {
        'merchantId': 'merchant.invalid.demo',
        'merchantName': 'Demo',
        'cardTypes': ['masterCard'],
        'isConsumerNameRequired': true,
        'isPhoneNumberRequired': false,
        'isEmailRequired': true,
        'isBillingAddressRequired': false,
      });
      final reply = await sdk.requestApplePay(
        cartItems: items,
        countryCode: 'US',
        currencyCode: 'USD',
      );
      expect(calls.map((c) => c.method), ['initApplePay', 'requestApplePay']);
      expect(calls.last.arguments, {
        'cartItems': [
          {'name': 'Item', 'price': 4.25}
        ],
        'currencyCode': 'USD',
        'countryCode': 'US',
      });
      expect(reply?.success, isTrue);
      expect(reply?.prime, 'test-prime');
      final reported = await sdk.applePayResult(result: approved);
      expect(calls, hasLength(3));
      expect(calls.last.method, 'applePayResult');
      expect(calls.last.arguments, {'result': approved});
      expect(reported?.success, isTrue);
    });
  }

  for (final os in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('$os preserves cancellation and error details without a prime',
        () async {
      debugDefaultTargetPlatformOverride = os;
      for (final status in [null, 42]) {
        final message = status == null ? 'Cancelled' : 'Unavailable';
        failure = {
          'success': false,
          'message': message,
          if (status != null) 'status': status,
        };
        final result = os == TargetPlatform.android
            ? await sdk.requestGooglePay(price: 4.25)
            : await sdk.requestApplePay(cartItems: items);
        expect(result?.success, isFalse);
        expect(result?.prime, isNull);
        expect(result?.message, message);
        expect(result?.status, status);
      }
      expect(calls, hasLength(2));
    });
  }

  test('unsupported wallets never invoke the native channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final google = await sdk.initGooglePay(merchantName: 'Demo');
    expect(google?.success, isFalse);
    expect((await sdk.requestGooglePay(price: 4.25))?.success, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final apple = await sdk.initApplePay(
      merchantId: 'merchant.invalid.demo',
      merchantName: 'Demo',
    );
    expect(apple?.success, isFalse);
    expect((await sdk.requestApplePay(cartItems: items))?.success, isFalse);
    expect((await sdk.applePayResult(result: false))?.success, isFalse);
    expect(calls, isEmpty);
  });

  testWidgets('hosted fields stay inactive on native platforms',
      (tester) async {
    final fields = TapPayWebFieldsController(
        appId: 123, appKey: 'offline', isSandbox: true);
    addTearDown(fields.dispose);
    await tester.pumpWidget(Column(children: [
      TapPayCardNumberField(controller: fields),
      TapPayExpiryField(controller: fields),
      TapPaySecurityCodeField(controller: fields),
    ]));
    expect(find.byType(HtmlElementView), findsNothing);
    expect(fields.isAttached, isFalse);
    await expectLater(fields.getPrime, throwsStateError);
    expect(calls, isEmpty);
  });

  test('prime diagnostics omit tokens and provider messages', () {
    final result = TapPayPrime(
        success: true, prime: 'private-token', message: 'private-message');
    expect(result.toString(), isNot(contains('private')));
  });
}
