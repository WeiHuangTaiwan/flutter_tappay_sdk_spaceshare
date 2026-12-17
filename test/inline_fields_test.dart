@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare_method_channel.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare_platform_interface.dart';
import 'package:flutter_tappay_sdk_spaceshare/tappay_web_fields.dart';
import 'package:web/web.dart' as web;

class _OfflinePlatform extends MethodChannelFlutterTapPaySdk {
  final servers = <String>[];
  int primes = 0;

  @override
  Future<void> setupSDK({
    required int appId,
    required String appKey,
    required String serverType,
  }) async {
    servers.add(serverType);
  }

  @override
  Future<String> getPrime() async {
    primes++;
    return 'offline-result';
  }
}

void main() {
  testWidgets(
    'inline fields fit their errors and preserve the Web prime callback',
    (tester) async {
      // Enable platform view creation, which Flutter web tests bypass by default.
      final environment = ui_web.TestEnvironment.instance;
      ui_web.TestEnvironment.setUp(
        ui_web.TestEnvironment(
          forceTestFonts: environment.forceTestFonts,
          disableFontFallbacks: environment.disableFontFallbacks,
          keepSemanticsDisabledOnUpdate:
              environment.keepSemanticsDisabledOnUpdate,
          defaultToTestUrlStrategy: environment.defaultToTestUrlStrategy,
        ),
      );
      addTearDown(() => ui_web.TestEnvironment.setUp(environment));
      final original = FlutterTapPaySdkPlatform.instance;
      final platform = _OfflinePlatform();
      FlutterTapPaySdkPlatform.instance = platform;
      final prior = globalContext.getProperty<JSAny?>('TPDirect'.toJS);
      JSObject? fields;
      JSFunction? update;
      final card = JSObject()
        ..setProperty(
          'setup'.toJS,
          ((JSObject options) {
            fields = options.getProperty<JSObject>('fields'.toJS);
          }).toJS,
        )
        ..setProperty(
          'onUpdate'.toJS,
          ((JSFunction callback) {
            update = callback;
          }).toJS,
        );
      globalContext.setProperty(
        'TPDirect'.toJS,
        JSObject()..setProperty('card'.toJS, card),
      );
      addTearDown(() {
        FlutterTapPaySdkPlatform.instance = original;
        if (prior == null) {
          globalContext.delete('TPDirect'.toJS);
        } else {
          globalContext.setProperty('TPDirect'.toJS, prior);
        }
      });
      final controller = TapPayWebFieldsController();
      final errors = <String>[];
      final valid = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 264,
                child: TapPayWebFieldsView(
                  inline: true,
                  appId: 0,
                  appKey: 'offline',
                  isSandbox: true,
                  localeCode: 'zh_Hant',
                  controller: controller,
                  onLoadError: errors.add,
                  onValidityChanged: valid.add,
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> settle() async {
        await tester.pump(const Duration(milliseconds: 40));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 70)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }

      await settle();
      // Automated Flutter tests do not composite platform views into the DOM.
      // Mount the actual production view so Chrome can measure wrapped labels.
      final surface = tester.widget<PlatformViewSurface>(
        find.byType(PlatformViewSurface),
      );
      final element = ui_web.platformViewRegistry.getViewById(
        surface.controller.viewId,
      ) as web.HTMLElement;
      if (!element.isConnected) {
        final mount = web.HTMLDivElement()..style.width = '264px';
        web.document.body!.appendChild(mount);
        mount.appendChild(element);
        addTearDown(() => mount.remove());
      }
      await settle();
      expect(errors, isEmpty);
      expect(platform.servers, ['sandbox']);
      expect(fields, isNotNull);
      expect(update, isNotNull);
      final host = web.document.querySelector(
        '.ss-tappay-fields.ss-tp-inline',
      )!;
      expect((host as web.HTMLElement).style.overflow, 'visible');
      final content = host.querySelector('.ss-tp-content')!;
      expect(content.querySelectorAll('.ss-tp-field').length, 4);
      expect(content.querySelectorAll('.ss-tp-grid .ss-tp-field').length, 2);
      expect(content.querySelectorAll('.ss-tp-frame .ss-tp-host').length, 3);
      expect(content.querySelectorAll('.ss-tp-label').length, 4);
      expect(content.querySelector('.ss-tp-hint'), isNull);
      final labels = content.querySelectorAll('.ss-tp-label');
      expect([for (int i = 0; i < 4; i++) labels.item(i)!.textContent],
          ['卡號', '持卡人姓名', '有效期限', '安全碼']);
      final name = web.document.querySelector('.ss-tappay-fields .ss-tp-name')!
          as web.HTMLInputElement;
      final rows = content.querySelectorAll('.ss-tp-field');
      web.DOMRect box(int index) =>
          (rows.item(index)! as web.HTMLElement).getBoundingClientRect();
      expect(box(0).width, equals(content.getBoundingClientRect().width));
      expect(box(1).width, equals(box(0).width));
      expect(box(1).top - box(0).bottom, 12);
      expect(box(2).top - box(1).bottom, 12);
      expect(box(2).width, equals(box(3).width));
      expect(box(2).height, equals(box(3).height));
      expect(box(3).left - box(2).right, 12);
      expect(box(2).top, equals(box(3).top));
      expect(box(2).right, lessThan(box(3).left));
      expect(content.scrollWidth, lessThanOrEqualTo(content.clientWidth));
      expect(name.placeholder, contains('WEI CHEN'));
      expect(name.getAttribute('aria-label'), '持卡人姓名');
      for (final key in ['number', 'expirationDate', 'ccv']) {
        final entry = fields!.getProperty<JSObject>(key.toJS);
        expect(
          entry
              .getProperty<web.HTMLElement>('element'.toJS)
              .classList
              .contains('ss-tp-host'),
          isTrue,
        );
      }
      double height() =>
          tester.getSize(find.byType(TapPayWebFieldsView)).height;
      void report(int code) {
        update!.callAsFunction(
          null,
          {
            'status': {'number': code, 'expiry': code, 'ccv': code},
            'canGetPrime': code == 0,
          }.jsify(),
        );
      }

      final normal = height();
      report(2);
      await settle();
      expect(content.querySelectorAll('.ss-tp-invalid').length, 3);
      final notices = content.querySelectorAll('.ss-tp-error');
      expect(notices.length, 3);
      for (var i = 0; i < notices.length; i++) {
        expect(
          (notices.item(i)! as web.HTMLElement).offsetHeight,
          greaterThan(0),
        );
      }
      expect(height(), greaterThan(normal));
      expect(height(), content.getBoundingClientRect().height.ceilToDouble());
      report(0);
      await settle();
      expect(height(), normal);
      await expectLater(controller.getPrime(), throwsStateError);
      expect(platform.primes, 0);
      name.value = ' TEST USER ';
      name.dispatchEvent(web.Event('input'));
      expect(valid.last, isTrue);
      final result = await controller.getPrime();
      expect(result.cardholderName, 'TEST USER');
      expect(result.prime, 'offline-result');
      expect(platform.primes, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(controller.isAttached, isFalse);
    },
  );
}
