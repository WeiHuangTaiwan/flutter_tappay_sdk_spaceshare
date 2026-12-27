/// Shared configuration for one checkout. Use only the TapPay client App Key.
final class TapPayConfig {
  const TapPayConfig({
    required this.appId,
    required this.appKey,
    required this.isSandbox,
    this.allowProviderUI = true,
  });

  final int appId;
  final String appKey;
  final bool isSandbox;

  /// Set false to prohibit even explicitly requested hosted fields and sheets.
  /// No controller renders UI on creation or preparation.
  final bool allowProviderUI;
}

enum PaymentMethod { creditCard, applePay, googlePay }

enum TapPayError {
  unsupportedPlatform,
  unavailable,
  invalidConfiguration,
  invalidInput,
  busy,
  cancelled,
  timedOut,
  providerFailure,
  disposed,
}

/// Never includes card data, credentials, provider payloads or exception text.
final class TapPayException implements Exception {
  const TapPayException(this.code, {this.status});
  final TapPayError code;
  final int? status;

  @override
  String toString() => 'TapPayException(${code.name}, status: $status)';
}

/// Immutable quote for a single checkout. Prepare again if the total changes.
final class WalletOrder {
  const WalletOrder({
    required this.merchantName,
    required this.amount,
    required this.label,
    this.merchantId = '',
    this.countryCode = 'TW',
    this.currencyCode = 'TWD',
  });

  /// Apple merchant identifier or Google Web merchant ID, never a server key.
  final String merchantId;
  final String merchantName;
  final String countryCode;
  final String currencyCode;
  final String label;
  final double amount;
}

/// App-owned DOM containers. Pass connected, empty HTML div elements on Web.
final class WebCardFields {
  const WebCardFields({
    required this.number,
    required this.expiry,
    required this.ccv,
  });
  final Object number;
  final Object expiry;
  final Object ccv;
}

/// Do not persist, serialize or log this value. For native use only.
final class CardInput {
  const CardInput({
    required this.cardNumber,
    required this.dueMonth,
    required this.dueYear,
    required this.cvv,
  });
  final String cardNumber;
  final String dueMonth;
  final String dueYear;
  final String cvv;
}

/// Per-field provider codes. 0 valid, 1 empty, 2 invalid, 3 editing.
final class CardStatus {
  const CardStatus({
    this.number = 1,
    this.expiry = 1,
    this.ccv = 1,
    this.canGetPrime = false,
  });
  final int number;
  final int expiry;
  final int ccv;
  final bool canGetPrime;
}

/// Internal adapter value, deliberately excluded from the package exports.
final class ProviderToken {
  const ProviderToken(this.prime, {this.cardLastFour, this.deviceId});
  final String prime;
  final String? cardLastFour;
  final String? deviceId;
}
