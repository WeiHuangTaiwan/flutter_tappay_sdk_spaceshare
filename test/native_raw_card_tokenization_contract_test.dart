@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare.dart';

void main() {
  const android =
      'android/src/main/kotlin/kent/chien/flutter_tappay_sdk_spaceshare';
  final iosPlugin =
      File('ios/Classes/FlutterTapPaySdkPlugin.swift').readAsStringSync();
  final androidCards = File('$android/TapPayCards.kt').readAsStringSync();

  test('native raw-card flows use the direct token API', () {
    final iosDirect =
        iosPlugin.split('TPDCard.setWithCardNumber(').last.split('\n  }').first;
    expect(iosPlugin, contains('TPDCard.setWithCardNumber('));
    expect(iosDirect, contains('.createToken(withGeoLocation: "UNKNOWN")'));
    expect(iosDirect, isNot(contains('.getPrime()')),
        reason: 'TapPay rejects raw-card getPrime calls with status 88011.');
    expect(androidCards, contains('client.createToken("UNKNOWN")'));
    expect(androidCards, isNot(contains('client.getPrime()')));
  });

  test('both native forms use the registered view type and form-only API', () {
    final androidForm = File('$android/TapPayFormView.kt').readAsStringSync();
    for (final source in [iosPlugin, androidForm]) {
      expect(source, contains(CreditCardController.nativeFormViewType));
      expect(source,
          matches(RegExp(r'TPDCard\.setup\(\w+\)[\s\S]*?\.getPrime\(\)')));
    }
  });
}
