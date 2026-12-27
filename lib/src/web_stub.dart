import 'types.dart';

/// Never invoked outside the browser. Keeps DOM types out of native builds.
final class WebAdapter {
  Future<void> prepare(
          TapPayConfig config, PaymentMethod method, WalletOrder? order) =>
      throw const TapPayException(TapPayError.unsupportedPlatform);
  Future<void> attach(
          WebCardFields fields, void Function(CardStatus) onUpdate) =>
      throw const TapPayException(TapPayError.unsupportedPlatform);
  Future<ProviderToken> getPrime(PaymentMethod method) =>
      throw const TapPayException(TapPayError.unsupportedPlatform);
  void detach() {}
  void dispose() {}
}
