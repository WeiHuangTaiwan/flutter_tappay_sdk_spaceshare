import 'web_fields_types.dart';

// Native applications can import the same package. They never create a DOM
// host, invoke JavaScript or fall back to a Flutter card number input.
class WebFieldsSession {
  Future<void> mount({
    required int appId,
    required String appKey,
    required bool isSandbox,
    required Map<FieldKind, FieldMount> fields,
    required void Function(TapPayWebFieldsStatus) onUpdate,
  }) async =>
      throw UnsupportedError('TapPay Fields require a browser.');

  Future<TapPayWebPrimeResult> getPrime() async =>
      throw UnsupportedError('TapPay Fields require a browser.');

  void close() {}
}
