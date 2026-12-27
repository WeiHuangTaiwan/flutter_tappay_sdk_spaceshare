@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare.dart';

const _config = TapPayConfig(appId: 1, appKey: 'fixture', isSandbox: true);
const _quote = WalletOrder(
    label: 'Order',
    merchantId: 'merchant.example',
    merchantName: 'Store',
    amount: 25);
const _card = CardInput(
    cardNumber: '4242424242424242', dueMonth: '12', dueYear: '30', cvv: '123');

Matcher _fails(TapPayError error) =>
    throwsA(isA<TapPayException>().having((e) => e.code, 'code', error));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_tappay_sdk_spaceshare');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  Object? Function(MethodCall)? mock;
  Future<void> fromNative(
      String method, Map<Object?, Object?> arguments) async {
    final data = channel.codec.encodeMethodCall(MethodCall(method, arguments));
    await messenger.handlePlatformMessage(channel.name, data, null);
  }

  Future<void> update(Map<Object?, Object?> binding,
          [Map<String, Object?> changes = const {}]) =>
      fromNative('nativeFormStatus', {
        ...binding,
        'number': 0,
        'expiry': 0,
        'ccv': 0,
        'canGetPrime': true,
        ...changes,
      });

  setUp(() {
    calls.clear();
    mock = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (mock != null) return mock!(call);
      if (call.method == 'isValidCard') return true;
      return {
        'success': true,
        if (call.method == 'requestApplePay')
          'attemptId': call.arguments['attemptId'],
        if (call.method == 'getPrimeByForm' ||
            call.method.startsWith('request') ||
            call.method == 'getPrimeByCardInfo')
          'prime': 'fake-token',
      };
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    group(platform.name, () {
      setUp(() {
        debugDefaultTargetPlatformOverride = platform;
      });

      test('credit card uses setup, validation and direct tokenization',
          () async {
        final card = CreditCardController(_config);
        addTearDown(card.dispose);
        expect(card.isAvailable, isFalse);
        expect(calls, isEmpty);
        await expectLater(
            card.getPrime(_card), _fails(TapPayError.unavailable));
        await card.prepare();
        expect(card.isAvailable, isTrue);
        expect(await card.validate(_card), isTrue);
        final token = await card.getPrime(_card);
        expect(token.method, PaymentMethod.creditCard);
        expect(token.prime, 'fake-token');
        expect(token.toString(), isNot(contains(token.prime)));
        expect(token.applePayCompletion, isNull);
        expect(calls.map((c) => c.method),
            ['initPayment', 'isValidCard', 'getPrimeByCardInfo']);
        expect(calls.first.arguments['isSandbox'], true);
        expect(calls.last.arguments.keys,
            unorderedEquals(['cardNumber', 'mm', 'yy', 'cvv']));
        await card.dispose();
        await expectLater(card.prepare(), _fails(TapPayError.disposed));
      });

      test('form uses status and view identity without sending card input',
          () async {
        final statuses = <CardStatus>[];
        final card =
            CreditCardController(_config, onStatusChanged: statuses.add);
        addTearDown(card.dispose);
        await expectLater(
            card.attachNativeForm(0), _fails(TapPayError.unavailable));
        expect(calls, isEmpty);
        await card.prepare();
        expect(calls.single.method, 'initPayment');
        await expectLater(
            card.attachNativeForm(-1), _fails(TapPayError.invalidInput));
        await card.attachNativeForm(0);
        expect(calls.last.method, 'attachNativeForm');
        final binding = calls.last.arguments as Map;
        expect(binding.keys, unorderedEquals(['viewId', 'bindingId']));
        expect(binding['viewId'], 0);
        expect(binding['bindingId'], isNotEmpty);
        await expectLater(card.attachNativeForm(1), _fails(TapPayError.busy));
        await expectLater(card.getPrime(), _fails(TapPayError.invalidInput));
        await expectLater(
            card.getPrime(_card), _fails(TapPayError.invalidInput));
        await expectLater(
            card.validate(_card), _fails(TapPayError.invalidInput));
        await update(binding, {'ccv': 3, 'canGetPrime': false});
        expect(statuses.single.ccv, 3);
        expect(card.canGetPrime, isFalse);
        await update(binding, {'expiry': '0'});
        expect(card.canGetPrime, isFalse);
        await update(binding, {'canGetPrime': false});
        expect(card.canGetPrime, isFalse);
        expect(calls, hasLength(2));
        await update(binding);
        expect(card.canGetPrime, isTrue);
        final token = await card.getPrime();
        expect(calls.last.method, 'getPrimeByForm');
        expect(calls.last.arguments, binding);
        expect(token.method, PaymentMethod.creditCard);
        expect(token.prime, 'fake-token');
        expect(token.applePayCompletion, isNull);
        await card.dispose();
        expect(calls.last.method, 'detachNativeForm');
        expect(calls.last.arguments, binding);
        expect(card.canGetPrime, isFalse);
        final count = statuses.length;
        await update(binding);
        expect(statuses, hasLength(count));
        await expectLater(
            card.attachNativeForm(0), _fails(TapPayError.disposed));
      });

      test('provider UI opt-out allows direct cards but forbids native forms',
          () async {
        final card = CreditCardController(const TapPayConfig(
            appId: 1,
            appKey: 'fixture',
            isSandbox: true,
            allowProviderUI: false));
        addTearDown(card.dispose);
        await card.prepare();
        await expectLater(
            card.attachNativeForm(3), _fails(TapPayError.unavailable));
        await card.getPrime(_card);
        expect(
            calls.map((c) => c.method), ['initPayment', 'getPrimeByCardInfo']);
      });

      test('view reuse rejects stale updates, stale disposal and late primes',
          () async {
        final card = CreditCardController(_config);
        addTearDown(card.dispose);
        await card.prepare();
        await card.attachNativeForm(8);
        final previous = calls.last.arguments as Map;
        await update(previous);
        final pending = Completer<Object>();
        mock = (call) => call.method == 'getPrimeByForm'
            ? pending.future
            : {'success': true};
        final late =
            expectLater(card.getPrime(), _fails(TapPayError.cancelled));
        await expectLater(card.getPrime(), _fails(TapPayError.busy));
        card.detach();
        expect(card.canGetPrime, isFalse);
        pending.complete({'success': true, 'prime': 'late'});
        await late;
        mock = null;
        await card.attachNativeForm(8);
        final current = calls.last.arguments as Map;
        expect(current['bindingId'], isNot(previous['bindingId']));
        await update(previous);
        await update(current, {'viewId': 2});
        expect(card.canGetPrime, isFalse);
        await update(current);
        await fromNative('nativeFormDisposed', previous);
        expect(card.canGetPrime, isTrue);
        await fromNative('nativeFormDisposed', current);
        await update(current);
        expect(card.canGetPrime, isFalse);
        await expectLater(card.getPrime(), _fails(TapPayError.invalidInput));
        await card.getPrime(_card);
        expect(calls.last.method, 'getPrimeByCardInfo');
      });

      test('failed or interrupted native attachment cannot stay ready',
          () async {
        final card = CreditCardController(_config);
        addTearDown(card.dispose);
        await card.prepare();
        mock = (_) => {'success': false, 'code': 'unavailable'};
        await expectLater(
            card.attachNativeForm(5), _fails(TapPayError.unavailable));
        expect(card.canGetPrime, isFalse);
        final pending = Completer<Object>();
        mock = (call) => call.method == 'attachNativeForm'
            ? pending.future
            : {'success': true};
        final late = expectLater(
            card.attachNativeForm(5), _fails(TapPayError.cancelled));
        card.detach();
        pending.complete({'success': true});
        await late;
        expect(card.canGetPrime, isFalse);
        mock = null;
        await card.attachNativeForm(5);
        await update(calls.last.arguments as Map);
        mock = (_) => {'success': true, 'prime': '  '};
        await expectLater(card.getPrime(), _fails(TapPayError.providerFailure));
      });

      test('keeps valid optional metadata and discards malformed values',
          () async {
        final controller = CreditCardController(_config);
        addTearDown(controller.dispose);
        await controller.prepare();
        var good = true;
        mock = (_) => {
              'success': true,
              'prime': 'test-token',
              'cardLastFour': good ? '0012' : '12345',
              'deviceId': good ? ' device-id ' : ' ',
            };
        final result = await controller.getPrime(_card);
        expect(result.cardLastFour, '0012');
        expect(result.deviceId, 'device-id');
        good = false;
        final other = await controller.getPrime(_card);
        expect(other.cardLastFour, isNull);
        expect(other.deviceId, isNull);
      });

      test('unsupported wallet fails without touching the provider', () async {
        if (platform == TargetPlatform.iOS) {
          final google = GooglePayController(_config);
          await expectLater(
              google.prepare(_quote), _fails(TapPayError.unsupportedPlatform));
          await expectLater(
              google.getPrime(), _fails(TapPayError.unsupportedPlatform));
          await google.dispose();
        } else {
          final apple = ApplePayController(_config);
          await expectLater(
              apple.prepare(_quote), _fails(TapPayError.unsupportedPlatform));
          await expectLater(
              apple.getPrime(), _fails(TapPayError.unsupportedPlatform));
          await apple.dispose();
        }
        expect(calls, isEmpty);
      });

      test(
          'native wallet prepares without presentation and requests only on demand',
          () async {
        final apple = platform == TargetPlatform.iOS;
        final wallet =
            apple ? ApplePayController(_config) : GooglePayController(_config);
        addTearDown(wallet.dispose);
        expect(calls, isEmpty);
        await wallet.prepare(_quote);
        expect(calls.map((c) => c.method),
            ['initPayment', apple ? 'initApplePay' : 'initGooglePay']);
        expect(
            calls.last.arguments.keys
                .where((k) => k.toString().endsWith('Required')),
            isEmpty);
        final token = await wallet.getPrime();
        expect(token.prime, 'fake-token');
        expect(token.attemptId, isNotEmpty);
        expect(calls.last.arguments['currencyCode'], 'TWD');
        if (apple) {
          expect(token.method, PaymentMethod.applePay);
          expect(calls.last.arguments['cartItems'].single['price'], 25.0);
          expect(calls.last.arguments['attemptId'], token.attemptId);
          await expectLater(wallet.getPrime(), _fails(TapPayError.busy));
          await token.applePayCompletion!.complete(paid: true);
          expect(calls.last.method, 'applePayResult');
          expect(calls.last.arguments,
              {'result': true, 'attemptId': token.attemptId});
          await expectLater(token.applePayCompletion!.complete(paid: false),
              _fails(TapPayError.invalidInput));
        } else {
          expect(token.method, PaymentMethod.googlePay);
          expect(calls.last.method, 'requestGooglePay');
          expect(calls.last.arguments['price'], 25.0);
          expect(token.applePayCompletion, isNull);
        }
      });

      test('provider UI opt-out blocks wallets before setup', () async {
        const config = TapPayConfig(
            appId: 1, appKey: 'key', isSandbox: true, allowProviderUI: false);
        final wallet = platform == TargetPlatform.iOS
            ? ApplePayController(config)
            : GooglePayController(config);
        await expectLater(
            wallet.prepare(_quote), _fails(TapPayError.unavailable));
        expect(calls, isEmpty);
        await wallet.dispose();
      });

      test('cancelled and timed out replies preserve only safe status',
          () async {
        final wallet = platform == TargetPlatform.iOS
            ? ApplePayController(_config)
            : GooglePayController(_config);
        addTearDown(wallet.dispose);
        await wallet.prepare(_quote);
        for (final code in [
          TapPayError.cancelled,
          TapPayError.timedOut,
          TapPayError.providerFailure
        ]) {
          mock = (_) => {
                'success': false,
                'code': code.name,
                'status': 42,
                'message': 'secret'
              };
          await expectLater(
              wallet.getPrime(),
              throwsA(isA<TapPayException>()
                  .having((e) => e.code, 'error', code)
                  .having((e) => e.status, 'status', 42)
                  .having((e) => e.toString(), 'diagnostic',
                      isNot(contains('secret')))));
        }
      });

      test('invalidated preparation cannot reuse the previous quote', () async {
        final wallet = platform == TargetPlatform.iOS
            ? ApplePayController(_config)
            : GooglePayController(_config);
        addTearDown(wallet.dispose);
        await wallet.prepare(_quote);
        await expectLater(
            wallet.prepare(const WalletOrder(
                merchantName: 'Store',
                merchantId: 'm',
                amount: double.nan,
                label: 'Item')),
            _fails(TapPayError.invalidInput));
        expect(wallet.isAvailable, isFalse);
        await expectLater(wallet.getPrime(), _fails(TapPayError.unavailable));
        expect(calls, hasLength(2));
      });
    });
  }

  test('late Apple Pay result cannot complete a different sheet', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final first = ApplePayController(_config);
    await first.prepare(_quote);
    final a = await first.getPrime();
    await first.dispose();
    expect(calls.last.method, 'cancelApplePay');
    expect(calls.last.arguments['attemptId'], a.attemptId);
    final second = ApplePayController(_config);
    addTearDown(second.dispose);
    await second.prepare(_quote);
    final b = await second.getPrime();
    expect(a.attemptId, isNot(b.attemptId));
    await expectLater(a.applePayCompletion!.complete(paid: true),
        _fails(TapPayError.disposed));
    expect(calls.where((c) => c.method == 'applePayResult'), isEmpty);
    await b.applePayCompletion!.complete(paid: false);
    expect(calls.last.arguments, {'attemptId': b.attemptId, 'result': false});
  });

  test('mismatched sheet identity never returns a token', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final apple = ApplePayController(_config);
    addTearDown(apple.dispose);
    await apple.prepare(_quote);
    mock = (_) => {'success': true, 'prime': 'wrong', 'attemptId': 'different'};
    await expectLater(apple.getPrime(), _fails(TapPayError.providerFailure));
  });

  test('native state rejects overlapping checkouts and discarded requests',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final card = CreditCardController(_config);
    addTearDown(card.dispose);
    await card.prepare();
    final next = CreditCardController(_config);
    addTearDown(next.dispose);
    await expectLater(next.prepare(), _fails(TapPayError.busy));
    final pending = Completer<Object>();
    mock = (_) => pending.future;
    final late =
        expectLater(card.getPrime(_card), _fails(TapPayError.disposed));
    await expectLater(card.getPrime(_card), _fails(TapPayError.busy));
    await card.dispose();
    pending.complete({'success': true, 'prime': 'too-late'});
    await late;
  });

  test('no token after failed setup or bad callback', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final card = CreditCardController(_config);
    addTearDown(card.dispose);
    await card.prepare();
    for (final bad in [null, '', '   ', 1]) {
      mock = (_) => {'success': true, 'prime': bad};
      await expectLater(
          card.getPrime(_card), _fails(TapPayError.providerFailure));
    }
    mock = (_) => {'success': false, 'code': 'invalidConfiguration'};
    await expectLater(card.prepare(), _fails(TapPayError.invalidConfiguration));
    await expectLater(card.getPrime(_card), _fails(TapPayError.unavailable));
  });

  test('active sandbox blocks production configuration', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final card = CreditCardController(_config);
    addTearDown(card.dispose);
    await card.prepare();
    final wallet = GooglePayController(
        const TapPayConfig(appId: 1, appKey: 'fixture', isSandbox: false));
    addTearDown(wallet.dispose);
    await expectLater(
        wallet.prepare(_quote), _fails(TapPayError.invalidConfiguration));
    expect(calls, hasLength(1));
  });

  test('SDK libraries contain no Flutter presentation components', () {
    for (final file
        in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      expect(
          file.readAsStringSync(),
          isNot(matches(RegExp(
              r'package:flutter/(material|widgets|cupertino|painting)\.dart|HtmlElementView|showDialog\(|setupGooglePayButton\('))),
          reason: file.path);
    }
  });
}
