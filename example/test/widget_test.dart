import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tappay_sdk_spaceshare_example/main.dart';

void main() {
  testWidgets('sandbox does not tokenize without client configuration',
      (tester) async {
    await tester.pumpWidget(const MyApp());
    expect(find.textContaining('Supply sandbox settings'), findsOneWidget);
    for (final button in tester.widgetList<ButtonStyleButton>(
      find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    )) {
      expect(button.onPressed, isNull);
    }
  });
}
