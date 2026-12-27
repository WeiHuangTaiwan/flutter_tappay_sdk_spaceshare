import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare.dart';
import 'package:web/web.dart' as web;

/// Flutter creates the elements before it inserts them into the document.
Future<void> waitForHosts(List<Object> hosts) async {
  final nodes = hosts.cast<web.HTMLDivElement>();
  for (final node in nodes) {
    node.style
      ..width = '100%'
      ..height = '100%';
  }
  for (var i = 0; i < 200; i++) {
    if (nodes.every((node) => node.isConnected)) return;
    await Future<void>.delayed(const Duration(milliseconds: 16));
  }
  throw const TapPayException(TapPayError.unavailable);
}
