import 'package:flutter/widgets.dart';

/// Field codes from TapPay: 0 valid, 1 empty, 2 invalid, 3 editing.
/// [canGetPrime] is the SDK's aggregate decision.
typedef TapPayWebFieldsStatus = ({
  int number,
  int expiry,
  int ccv,
  bool canGetPrime,
});

/// Only successful requests return this object. The one-time prime belongs
/// to the current checkout. Do not log, persist or put it in a URL.
final class TapPayWebPrimeResult {
  const TapPayWebPrimeResult({
    required this.prime,
    this.cardLastFour = '',
    this.deviceId = '',
  });

  final String prime;

  /// Exactly four digits or an empty string if the SDK omitted them.
  final String cardLastFour;

  /// Optional risk-control metadata, empty when unavailable.
  final String deviceId;
}

/// Stable failure information without the original payment payload.
final class TapPayWebPrimeException extends StateError {
  TapPayWebPrimeException(super.message, {this.status});
  final int? status;
}

enum FieldKind {
  number('number', 'input.card-number'),
  expiry('expirationDate', 'input.expiration-date'),
  securityCode('ccv', 'input.ccv');

  const FieldKind(this.field, this.selector);
  final String field;
  final String selector;
}

typedef FieldMount = ({Object element, String placeholder, TextStyle? style});
