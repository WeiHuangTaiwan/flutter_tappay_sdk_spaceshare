@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare_platform_interface.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare_web.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare.dart';
import 'package:web/web.dart' as web;

// Keep the real plugin and callback bridge. Only replace the external script.
class _OfflineTapPay {
  final setups = <(int, String, String)>[];
  final configs = <JSObject>[];
  final callbacks = <JSFunction>[];
  final sdk = JSObject();
  int requests = 0;
  bool defer = false;
  JSFunction? pending;
  int status = 0;
  String prime = 'test-token';
  String? lastFour = '0031';

  void install() {
    final platform = FlutterTapPaySdkPlatform.instance;
    final key = 'TPDirect'.toJS;
    final previous = globalContext.getProperty<JSAny?>(key);
    final card = JSObject()
      ..setProperty('setup'.toJS, ((JSObject c) => configs.add(c)).toJS)
      ..setProperty('onUpdate'.toJS, ((JSFunction f) => callbacks.add(f)).toJS)
      ..setProperty('getPrime'.toJS, _respond.toJS);
    sdk
      ..setProperty('card'.toJS, card)
      ..setProperty('setupSDK'.toJS, _setup.toJS)
      ..setProperty('getDeviceId'.toJS, (() => 'test-device'.toJS).toJS);
    globalContext.setProperty(key, sdk);
    FlutterTapPaySdkPlatform.instance = FlutterTapPaySdkWeb();
    addTearDown(() {
      FlutterTapPaySdkPlatform.instance = platform;
      if (previous == null) {
        globalContext.delete(key);
      } else {
        globalContext.setProperty(key, previous);
      }
    });
  }

  void _setup(JSNumber id, JSString key, JSString server) {
    setups.add((id.toDartInt, key.toDart, server.toDart));
  }

  void _respond(JSFunction callback) {
    requests++;
    if (defer) {
      pending = callback;
      return;
    }
    callback.callAsFunction(
        null,
        {
          'status': status,
          'card': {'prime': prime, if (lastFour != null) 'lastfour': lastFour},
        }.jsify());
  }

  void update({int expiry = 0, int ccv = 0}) {
    callbacks.single.callAsFunction(
        null,
        {
          'status': {'number': 0, 'expiry': expiry, 'ccv': ccv},
          'canGetPrime': expiry == 0 && ccv == 0,
        }.jsify());
  }
}

Widget _fields(TapPayWebFieldsController controller,
    {bool complete = true, Key? securityKey}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      children: [
        SizedBox(
          width: 82,
          height: 28,
          child:
              TapPayExpiryField(controller: controller, placeholder: 'Expiry'),
        ),
        SizedBox(
          width: 243,
          height: 35,
          child: TapPayCardNumberField(
            controller: controller,
            style: const TextStyle(fontSize: 17),
            placeholder: 'Number',
          ),
        ),
        if (complete)
          SizedBox(
            width: 68,
            height: 31,
            child: TapPaySecurityCodeField(
                key: securityKey, controller: controller),
          ),
      ],
    ),
  );
}

// Widget tests normally skip platform view creation and DOM composition.
Future<List<web.HTMLElement>> _render(
    WidgetTester tester, TapPayWebFieldsController controller,
    {Key? securityKey}) async {
  final env = ui.TestEnvironment.instance;
  ui.TestEnvironment.setUp(ui.TestEnvironment(
    forceTestFonts: env.forceTestFonts,
    disableFontFallbacks: env.disableFontFallbacks,
    keepSemanticsDisabledOnUpdate: env.keepSemanticsDisabledOnUpdate,
    defaultToTestUrlStrategy: env.defaultToTestUrlStrategy,
  ));
  addTearDown(() => ui.TestEnvironment.setUp(env));
  await tester.pumpWidget(_fields(controller, securityKey: securityKey));
  await tester.pump();
  final hosts = <web.HTMLElement>[];
  final surfaces =
      tester.widgetList<PlatformViewSurface>(find.byType(PlatformViewSurface));
  for (final surface in surfaces) {
    final id = surface.controller.viewId;
    final host = ui.platformViewRegistry.getViewById(id) as web.HTMLElement;
    hosts.add(host);
    if (!host.isConnected) {
      final wrapper = host.parentElement ?? host;
      web.document.body!.appendChild(wrapper);
      addTearDown(() => wrapper.remove());
    }
  }
  await tester.pump(const Duration(milliseconds: 100));
  expect(hosts.toSet(), hasLength(3));
  return hosts;
}

void main() {
  late _OfflineTapPay tapPay;
  late TapPayWebFieldsController controller;
  final valid = <bool>[];
  final errors = <String>[];

  setUp(() {
    valid.clear();
    errors.clear();
    tapPay = _OfflineTapPay()..install();
    controller = TapPayWebFieldsController(
      appId: 123,
      appKey: 'offline',
      isSandbox: true,
      onValidityChanged: valid.add,
      onLoadError: errors.add,
    );
    addTearDown(controller.dispose);
  });

  testWidgets('three bare hosts share setup and survive a parent rebuild',
      (tester) async {
    final hosts = await _render(tester, controller);
    expect(errors, isEmpty);
    expect(tapPay.setups, [(123, 'offline', 'sandbox')]);
    final config = tapPay.configs.single;
    final fields = config.getProperty<JSObject>('fields'.toJS);
    final styles = config.getProperty<JSObject>('styles'.toJS).dartify() as Map;
    expect(styles['input.card-number']['font-size'], matches(r'^17(\.0)?px$'));
    expect(tester.getSize(find.byType(TapPayCardNumberField)),
        const Size(243, 35));
    expect(find.byType(EditableText), findsNothing);
    for (final (index, key, hint) in [
      (0, 'expirationDate', 'Expiry'),
      (1, 'number', 'Number'),
      (2, 'ccv', ''),
    ]) {
      final entry = fields.getProperty<JSObject>(key.toJS);
      final host = entry.getProperty<web.HTMLElement>('element'.toJS);
      expect(host, hosts[index]);
      expect(entry.getProperty<JSString>('placeholder'.toJS).toDart, hint);
      expect(host.childNodes.length, 0);
      final css = web.window.getComputedStyle(host);
      expect(css.padding, '0px');
      expect(css.margin, '0px');
      expect(css.borderTopWidth, '0px');
      expect(css.borderRadius, '0px');
      expect(css.backgroundColor, 'rgba(0, 0, 0, 0)');
    }

    final frame = web.HTMLIFrameElement();
    hosts[1].appendChild(frame);
    tapPay.update();
    await tester.pumpWidget(_fields(controller));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tapPay.setups, hasLength(1));
    expect(tapPay.configs, hasLength(1));
    expect(tapPay.callbacks, hasLength(1));
    expect(hosts[1].firstChild, frame);
    expect(controller.canGetPrime, isTrue);

    await tester.pumpWidget(_fields(controller, complete: false));
    await tester.pump();
    tapPay.update(); // A callback from a now-incomplete group must be ignored.
    expect(controller.isAttached, isFalse);
    expect(controller.canGetPrime, isFalse);
    await expectLater(controller.getPrime, throwsStateError);
    expect(tapPay.requests, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('validation gates one prime request and safe optional metadata',
      (tester) async {
    await _render(tester, controller);
    expect(controller.isAttached, isTrue);
    tapPay.update(expiry: 2, ccv: 3);
    final state = controller.status;
    expect((state.number, state.expiry, state.ccv), (0, 2, 3));
    expect(controller.canGetPrime, isFalse);
    await expectLater(controller.getPrime, throwsStateError);
    expect(tapPay.requests, 0);
    tapPay.update();
    expect(valid.last, isTrue);
    final response = await controller.getPrime();
    expect(tapPay.requests, 1);
    expect(response.prime, 'test-token');
    expect(response.cardLastFour, '0031');
    expect(response.deviceId, 'test-device');

    tapPay.sdk.delete('getDeviceId'.toJS);
    for (final invalid in [null, '12345', 'abcd']) {
      tapPay.lastFour = invalid;
      final partial = await controller.getPrime();
      expect(partial.prime, 'test-token');
      expect(partial.cardLastFour, isEmpty);
      expect(partial.deviceId, isEmpty);
    }
    tapPay.status = 1;
    await expectLater(controller.getPrime, throwsStateError);
    tapPay.status = 0;
    tapPay.prime = '';
    await expectLater(controller.getPrime, throwsStateError);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('blocks concurrent requests and discards a late prime',
      (tester) async {
    await _render(tester, controller);
    tapPay.update();
    tapPay.defer = true;
    final pending = expectLater(controller.getPrime(), throwsStateError);
    await expectLater(controller.getPrime, throwsStateError);
    expect(tapPay.requests, 1);
    controller.dispose();
    tapPay.update();
    tapPay.pending!.callAsFunction(
        null,
        {
          'status': 0,
          'card': {'prime': 'late-token'}
        }.jsify());
    await pending;
    expect(controller.canGetPrime, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('replacing one host invalidates the old group', (tester) async {
    await _render(tester, controller);
    tapPay.update();
    await _render(tester, controller, securityKey: const ValueKey('new'));
    expect(controller.isAttached, isTrue);
    expect(controller.canGetPrime, isFalse);
    expect(tapPay.configs, hasLength(2));
    expect(errors, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('malformed metadata and SDK exceptions cannot expose payloads',
      (tester) async {
    await _render(tester, controller);
    tapPay.update();
    tapPay.sdk.setProperty(
        'getDeviceId'.toJS, (() => {'unexpected': 'private'}.jsify()).toJS);
    expect((await controller.getPrime()).deviceId, isEmpty);
    final card = tapPay.sdk.getProperty<JSObject>('card'.toJS);
    void fail(JSFunction callback) => throw StateError('private');
    card.setProperty('getPrime'.toJS, fail.toJS);
    await expectLater(
        controller.getPrime,
        throwsA(isA<TapPayWebPrimeException>().having(
            (error) => error.toString(),
            'message',
            isNot(contains('private')))));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('raw card parameters never trigger the Web SDK', () async {
    final result = await FlutterTapPaySdk()
        .getCardPrime(cardNumber: 'raw', dueMonth: '', dueYear: '', cvv: '');
    expect(result?.success, isFalse);
    await expectLater(
        FlutterTapPaySdk.getUniversalPrime(
            appId: 123, appKey: 'offline', isSandbox: true, cvv: 'raw'),
        throwsArgumentError);
    expect(tapPay.setups, isEmpty);
    expect(tapPay.requests, 0);
  });
}
