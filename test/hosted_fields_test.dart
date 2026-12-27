@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare.dart';
import 'package:web/web.dart' as web;

const _config = TapPayConfig(appId: 1, appKey: 'offline', isSandbox: true);
const _order = WalletOrder(
    merchantId: 'merchant.example',
    merchantName: 'Example',
    amount: 12.5,
    label: 'Order');

Matcher _fails(TapPayError code) =>
    throwsA(isA<TapPayException>().having((e) => e.code, 'code', code));

void _replaceGlobal(String name, JSObject replacement) {
  final key = name.toJS;
  final original = globalContext.getProperty<JSAny?>(key);
  globalContext.setProperty(key, replacement);
  addTearDown(() {
    if (original == null) {
      globalContext.delete(key);
    } else {
      globalContext.setProperty(key, original);
    }
  });
}

// Only the external provider is replaced. Keep the JS interop, DOM and public
// controllers intact. Model the SDK's single replaceable card callback.
class _Provider {
  final sdk = JSObject();
  final card = JSObject();
  final apple = JSObject();
  final google = JSObject();
  final configurations = <(int, String, String)>[];
  final fieldConfigs = <JSObject>[];
  final updates = <JSFunction>[];
  final appleOrders = <Map>[];
  final googleOrders = <Map>[];
  final appleSettings = <Map>[];
  final googleSettings = <Map>[];
  bool walletReady = true;
  bool appleSupported = true;
  bool deferCard = false;
  int cardRequests = 0;
  int appleRequests = 0;
  int googleRequests = 0;
  JSFunction? pendingCard;

  _Provider() {
    void configure(JSNumber id, JSString key, JSString server) {
      configurations.add((id.toDartInt, key.toDart, server.toDart));
    }

    card
      ..setProperty('setup'.toJS, _mount.toJS)
      ..setProperty('onUpdate'.toJS, ((JSFunction f) => updates.add(f)).toJS)
      ..setProperty(
          'getPrime'.toJS,
          ((JSFunction callback) {
            cardRequests++;
            pendingCard = callback;
            if (!deferCard) resolveCard('card-token');
          }).toJS);
    apple
      ..setProperty('checkAvailability'.toJS, (() => appleSupported.toJS).toJS)
      ..setProperty('setupApplePay'.toJS,
          ((JSObject v) => appleSettings.add(v.dartify() as Map)).toJS)
      ..setProperty(
          'setupPaymentRequest'.toJS,
          ((JSObject data, JSFunction cb) {
            appleOrders.add(data.dartify() as Map);
            cb.callAsFunction(
                null,
                {
                  'browserSupportPaymentRequest': true,
                  'canMakePaymentWithActiveCard': walletReady,
                }.jsify());
          }).toJS)
      ..setProperty(
          'getPrime'.toJS,
          ((JSFunction cb) {
            appleRequests++;
            cb.callAsFunction(
                null,
                {
                  'status': 0,
                  'prime': 'apple-token',
                  'card': {'lastfour': '0012'},
                }.jsify());
          }).toJS);
    google
      ..setProperty('setupGooglePay'.toJS,
          ((JSObject v) => googleSettings.add(v.dartify() as Map)).toJS)
      ..setProperty(
          'setupPaymentRequest'.toJS,
          ((JSObject data, JSFunction cb) {
            googleOrders.add(data.dartify() as Map);
            cb.callAsFunction(
                null, null, {'canUseGooglePay': walletReady}.jsify());
          }).toJS)
      ..setProperty(
          'getPrime'.toJS,
          ((JSFunction cb) {
            googleRequests++;
            // The pinned SDK often sends just the first two arguments.
            cb.callAsFunction(null, null, 'google-token'.toJS);
          }).toJS);
    sdk
      ..setProperty('setupSDK'.toJS, configure.toJS)
      ..setProperty('getDeviceId'.toJS, (() => 'test-device'.toJS).toJS)
      ..setProperty('card'.toJS, card)
      ..setProperty('paymentRequestApi'.toJS, apple)
      ..setProperty('googlePay'.toJS, google);
    _replaceGlobal('TPDirect', sdk);
    _replaceGlobal(
        'google',
        {
          'payments': {
            'api': {'PaymentsClient': (() {}).toJS}
          }
        }.jsify()! as JSObject);
  }

  void _mount(JSObject config) {
    fieldConfigs.add(config);
    final fields = config.getProperty<JSObject>('fields'.toJS);
    for (final key in ['number', 'expirationDate', 'ccv']) {
      final field = fields.getProperty<JSObject>(key.toJS);
      final el = field.getProperty<web.HTMLDivElement>('element'.toJS);
      el.appendChild(web.HTMLIFrameElement());
    }
  }

  void update({int ccv = 0, int? index}) {
    final cb = index == null ? updates.last : updates[index];
    cb.callAsFunction(
        null,
        {
          'canGetPrime': ccv == 0,
          'status': {'number': 0, 'expiry': 0, 'ccv': ccv}
        }.jsify());
  }

  void resolveCard(String prime) {
    pendingCard!.callAsFunction(
        null,
        {
          'status': 0,
          'card': {'prime': prime, 'lastfour': '0031'}
        }.jsify());
  }
}

web.HTMLDivElement _host() {
  final host = web.HTMLDivElement();
  web.document.body!.appendChild(host);
  addTearDown(() => host.remove());
  return host;
}

WebCardFields _fields() =>
    WebCardFields(number: _host(), expiry: _host(), ccv: _host());

void main() {
  late _Provider provider;
  late CreditCardController cards;
  late ApplePayController apple;
  late GooglePayController google;

  setUp(() {
    provider = _Provider();
    cards = CreditCardController(_config);
    apple = ApplePayController(_config);
    google = GooglePayController(_config);
    addTearDown(cards.dispose);
    addTearDown(apple.dispose);
    addTearDown(google.dispose);
  });

  test('only sandbox Google Pay permits an omitted Web merchant ID', () async {
    const order = WalletOrder(merchantName: 'Shop', label: 'Test', amount: 1);
    await expectLater(
        apple.prepare(order), _fails(TapPayError.invalidConfiguration));
    final live = GooglePayController(
        const TapPayConfig(appId: 2, appKey: 'offline', isSandbox: false));
    addTearDown(live.dispose);
    await expectLater(
        live.prepare(order), _fails(TapPayError.invalidConfiguration));
    expect(provider.configurations, isEmpty);
    await google.prepare(order);
    expect(provider.googleSettings.single.containsKey('googleMerchantId'),
        isFalse);
  });

  test('a blocked script fails closed and can be retried', () async {
    globalContext.delete('TPDirect'.toJS);
    final script = web.HTMLScriptElement()
      ..type = 'application/json'
      ..src = 'https://js.tappaysdk.com/sdk/tpdirect/blocked';
    web.document.head!.appendChild(script);
    addTearDown(() => script.remove());
    final loading = cards.prepare();
    script.dispatchEvent(web.Event('error'));
    await expectLater(loading, _fails(TapPayError.unavailable));
    expect(cards.isAvailable, isFalse);
    expect(script.isConnected, isTrue);
    globalContext.setProperty('TPDirect'.toJS, provider.sdk);
    await cards.prepare();
    expect(cards.isAvailable, isTrue);
  });

  test('one SDK setup, no checkout UI, correct wallet payloads and callbacks',
      () async {
    final initial = web.document.body!.children.length;
    await cards.prepare();
    await apple.prepare(_order);
    await google.prepare(_order);
    expect(provider.configurations, [(1, 'offline', 'sandbox')]);
    expect(web.document.body!.children.length, initial);
    expect(provider.fieldConfigs, isEmpty);
    expect(provider.appleRequests + provider.googleRequests, 0);
    expect(apple.isAvailable && google.isAvailable, isTrue);
    expect(provider.appleSettings.single,
        {'merchantIdentifier': 'merchant.example', 'countryCode': 'TW'});
    expect(provider.appleOrders.single['supportedMethods'], ['apple_pay']);
    expect(provider.appleOrders.single['total']['amount'],
        {'currency': 'TWD', 'value': '12.5'});
    expect(
        provider.googleSettings.single['googleMerchantId'], 'merchant.example');
    expect(provider.googleSettings.single['allowedCardAuthMethods'],
        ['PAN_ONLY', 'CRYPTOGRAM_3DS']);
    expect(provider.googleOrders.single['price'], '12.5');
    expect(provider.googleOrders.single['currency'], 'TWD');

    final appleRequest = apple.getPrime();
    expect(provider.appleRequests, 1,
        reason: 'must start in the click handler');
    final a = await appleRequest;
    expect(a.prime, 'apple-token');
    expect(a.method, PaymentMethod.applePay);
    expect(a.cardLastFour, '0012');
    expect(a.applePayCompletion, isNull);
    final googleRequest = google.getPrime();
    expect(provider.googleRequests, 1,
        reason: 'must start in the click handler');
    final g = await googleRequest;
    expect(g.prime, 'google-token');
    expect(g.method, PaymentMethod.googlePay);
    expect(g.cardLastFour, isNull);
    expect(g.attemptId, isNot(a.attemptId));
  });

  test(
      'explicitly binds three unstyled hosts and ignores old updates on reattach',
      () async {
    await cards.prepare();
    final fields = _fields();
    final number = fields.number as web.HTMLDivElement;
    number.style.width = '123px';
    await cards.attach(fields);
    expect(number.style.width, '123px');
    final config = provider.fieldConfigs.single;
    expect(config.has('styles'), isFalse);
    final actual = config.getProperty<JSObject>('fields'.toJS);
    for (final entry in {
      'number': fields.number,
      'expirationDate': fields.expiry,
      'ccv': fields.ccv
    }.entries) {
      final item = actual.getProperty<JSObject>(entry.key.toJS);
      expect(item.getProperty<JSObject>('element'.toJS), entry.value);
      expect(item.has('placeholder'), isFalse);
    }
    provider.update(ccv: 2);
    expect(cards.status.ccv, 2);
    expect(cards.canGetPrime, isFalse);
    await expectLater(cards.getPrime, _fails(TapPayError.invalidInput));
    expect(provider.cardRequests, 0);
    provider.update();
    expect(cards.canGetPrime, isTrue);
    final token = await cards.getPrime();
    expect(token.prime, 'card-token');
    expect(token.cardLastFour, '0031');
    expect(token.deviceId, 'test-device');
    expect(token.method, PaymentMethod.creditCard);
    expect(token.toString(), isNot(contains(token.prime)));

    final child = web.HTMLSpanElement();
    number.appendChild(child);
    cards.detach();
    expect(number.firstChild, child);
    expect(number.children.length, 1);
    await cards.attach(_fields());
    provider.update(index: 0);
    expect(cards.canGetPrime, isFalse);
    provider.update();
    expect(cards.canGetPrime, isTrue);
    expect(provider.configurations, hasLength(1));
    expect(provider.fieldConfigs, hasLength(2));

    cards.detach();
    child.remove();
    await cards.attach(fields);
    expect(number.children.length, 1);
    expect(provider.configurations, hasLength(1));
  });

  test('optional wallet metadata is validated without logging the response',
      () async {
    await google.prepare(_order);
    provider.sdk.delete('getDeviceId'.toJS);
    void withDetail(JSFunction cb) {
      cb.callAsFunction(
          null,
          null,
          'google-prime'.toJS,
          {
            'card_info': {'lastfour': '0001', 'ignored': 'private'},
          }.jsify());
    }

    provider.google.setProperty('getPrime'.toJS, withDetail.toJS);
    final token = await google.getPrime();
    expect(token.cardLastFour, '0001');
    expect(token.deviceId, isNull);
    expect(token.toString(), isNot(contains('private')));
    void malformed(JSFunction cb) {
      cb.callAsFunction(
          null,
          null,
          'google-prime'.toJS,
          {
            'card_info': {'lastfour': 'invalid'}
          }.jsify());
    }

    provider.google.setProperty('getPrime'.toJS, malformed.toJS);
    expect((await google.getPrime()).cardLastFour, isNull);
  });

  test('an active owner blocks duplicate card controllers until disposal',
      () async {
    await cards.prepare();
    final other = CreditCardController(_config);
    addTearDown(other.dispose);
    await expectLater(other.prepare(), _fails(TapPayError.busy));
    await cards.dispose();
    await other.prepare();
    await other.attach(_fields());
    expect(provider.configurations, hasLength(1));
    expect(provider.fieldConfigs, hasLength(1));
  });

  test('removing a host during a request invalidates its reply', () async {
    await cards.prepare();
    final fields = _fields();
    await cards.attach(fields);
    provider.update();
    provider.deferCard = true;
    final pending =
        expectLater(cards.getPrime(), _fails(TapPayError.cancelled));
    (fields.number as web.HTMLDivElement).remove();
    provider.resolveCard('stale-token');
    await pending;
  });

  test('invalid, shared, disconnected and occupied containers are rejected',
      () async {
    await cards.prepare();
    final host = _host();
    for (final bad in [
      host,
      web.HTMLDivElement(),
      _host()..textContent = 'keep',
      'raw input'
    ]) {
      await expectLater(
          cards.attach(WebCardFields(number: host, expiry: _host(), ccv: bad)),
          _fails(TapPayError.invalidInput));
    }
    expect(provider.fieldConfigs, isEmpty);
    expect(provider.cardRequests, 0);
  });

  test('unavailable wallets throw before any sheet can open', () async {
    provider.walletReady = false;
    await expectLater(google.prepare(_order), _fails(TapPayError.unavailable));
    await expectLater(apple.prepare(_order), _fails(TapPayError.unavailable));
    expect(google.isAvailable || apple.isAvailable, isFalse);
    provider.appleSupported = false;
    await expectLater(apple.prepare(_order), _fails(TapPayError.unavailable));
    expect(provider.appleOrders, hasLength(1));
    expect(provider.appleRequests + provider.googleRequests, 0);
  });

  test('recognizes both wallet cancellations and redacts provider failures',
      () async {
    await google.prepare(_order);
    await apple.prepare(_order);
    void cancelGoogle(JSFunction cb) {
      cb.callAsFunction(
          null,
          {
            'status': 2200,
            'originalError': {'statusCode': 'CANCELED'}
          }.jsify(),
          null);
    }

    void cancelApple(JSFunction cb) {
      cb.callAsFunction(
          null,
          {
            'status': 401,
            'originalError': {'type': 'cancel'}
          }.jsify());
    }

    provider.google.setProperty('getPrime'.toJS, cancelGoogle.toJS);
    provider.apple.setProperty('getPrime'.toJS, cancelApple.toJS);
    await expectLater(google.getPrime, _fails(TapPayError.cancelled));
    await expectLater(apple.getPrime, _fails(TapPayError.cancelled));
    void fail(JSFunction cb) {
      cb.callAsFunction(null, {'status': 403, 'msg': 'private'}.jsify());
    }

    provider.apple.setProperty('getPrime'.toJS, fail.toJS);
    await expectLater(
        apple.getPrime,
        throwsA(isA<TapPayException>()
            .having((e) => e.status, 'status', 403)
            .having(
                (e) => e.toString(), 'message', isNot(contains('private')))));
  });

  test('host-managed script loads once and configuration is pinned to the page',
      () async {
    globalContext.delete('TPDirect'.toJS);
    const selector = 'script[src^="https://js.tappaysdk.com/sdk/tpdirect/"]';
    // Inert type keeps the fixture offline. Supply the load notification below.
    final script = web.HTMLScriptElement()
      ..type = 'application/json'
      ..src = 'https://js.tappaysdk.com/sdk/tpdirect/offline';
    web.document.head!.appendChild(script);
    addTearDown(() => script.remove());
    final loading = cards.prepare();
    expect(web.document.querySelectorAll(selector).length, 1);
    globalContext.setProperty('TPDirect'.toJS, provider.sdk);
    script.dispatchEvent(web.Event('load'));
    await loading;
    await cards.dispose();
    final other = CreditCardController(
        const TapPayConfig(appId: 2, appKey: 'other', isSandbox: false));
    addTearDown(other.dispose);
    await expectLater(
        other.prepare(), _fails(TapPayError.invalidConfiguration));
    expect(provider.configurations, hasLength(1));
    expect(script.isConnected, isTrue);
  });

  test('provider UI opt-out rejects all Web methods before any SDK calls',
      () async {
    const disabled = TapPayConfig(
        appId: 1, appKey: 'offline', isSandbox: true, allowProviderUI: false);
    final c = CreditCardController(disabled);
    final a = ApplePayController(disabled);
    final g = GooglePayController(disabled);
    addTearDown(c.dispose);
    addTearDown(a.dispose);
    addTearDown(g.dispose);
    await expectLater(c.prepare(), _fails(TapPayError.unavailable));
    await expectLater(a.prepare(_order), _fails(TapPayError.unavailable));
    await expectLater(g.prepare(_order), _fails(TapPayError.unavailable));
    expect(provider.configurations, isEmpty);
    expect(provider.fieldConfigs, isEmpty);
  });

  test('rejects Web raw input, malformed responses, and unmounted fields',
      () async {
    await cards.prepare();
    final fields = _fields();
    await cards.attach(fields);
    provider.update();
    const input =
        CardInput(cardNumber: 'raw', dueMonth: '12', dueYear: '28', cvv: 'raw');
    await expectLater(cards.validate(input), _fails(TapPayError.invalidInput));
    await expectLater(cards.getPrime(input), _fails(TapPayError.invalidInput));
    expect(provider.cardRequests, 0);
    void malformed(JSFunction cb) {
      cb.callAsFunction(
          null,
          {
            'status': 0,
            'card': {'prime': '  '}
          }.jsify());
    }

    provider.card.setProperty('getPrime'.toJS, malformed.toJS);
    await expectLater(cards.getPrime, _fails(TapPayError.providerFailure));
    (fields.ccv as web.HTMLDivElement).remove();
    await expectLater(cards.getPrime, _fails(TapPayError.invalidInput));
  });

  test('disposed controller cannot return its late token or update fields',
      () async {
    await cards.prepare();
    await cards.attach(_fields());
    provider.update();
    provider.deferCard = true;
    final pending = expectLater(cards.getPrime(), _fails(TapPayError.disposed));
    await cards.dispose();
    provider.update();
    provider.resolveCard('stale-token');
    await pending;
    expect(cards.canGetPrime, isFalse);
    await expectLater(cards.getPrime, _fails(TapPayError.disposed));
  });

  testWidgets('late readiness cannot reactivate a timed-out wallet',
      (tester) async {
    late JSFunction callback;
    void defer(JSObject request, JSFunction cb) {
      callback = cb;
    }

    provider.google.setProperty('setupPaymentRequest'.toJS, defer.toJS);
    final pending =
        expectLater(google.prepare(_order), _fails(TapPayError.timedOut));
    await tester.pump();
    await tester.pump(const Duration(seconds: 31));
    await pending;
    await expectLater(google.prepare(_order), _fails(TapPayError.busy));
    callback.callAsFunction(null, null, {'canUseGooglePay': true}.jsify());
    await tester.pump();
    expect(google.isAvailable, isFalse);
    await expectLater(google.getPrime, _fails(TapPayError.unavailable));
    expect(provider.googleRequests, 0);
  });

  testWidgets('timed-out callback remains quarantined until the original reply',
      (tester) async {
    await cards.prepare();
    await cards.attach(_fields());
    provider.update();
    provider.deferCard = true;
    final timedOut =
        expectLater(cards.getPrime(), _fails(TapPayError.timedOut));
    await expectLater(cards.getPrime, _fails(TapPayError.busy));
    await tester.pump(const Duration(seconds: 31));
    await timedOut;
    await expectLater(cards.getPrime, _fails(TapPayError.busy));
    expect(provider.cardRequests, 1);
    provider.resolveCard('stale-token');
    await tester.pump();
    provider.deferCard = false;
    expect((await cards.getPrime()).prime, 'card-token');
    expect(provider.cardRequests, 2);
  });
}
