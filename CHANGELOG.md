## 0.5.0

- Add optional iOS and Android `TPDForm` support to `CreditCardController`.
  The host creates a platform view and calls `attachNativeForm(viewId)`.
  Native direct entry remains the default.
- Breaking change. Use the public import and `CreditCardController`,
  `ApplePayController` or `GooglePayController`. Remove platform imports,
  field widgets, legacy payment helpers and cardholder-only tokenization.
- Require an explicit environment. Keep all app UI in the host. Attach Web
  fields explicitly and start wallets only from the host's payment action.
- Add Apple Pay and Google Pay on supported browsers. Report native iOS
  Google Pay and Android Apple Pay as unsupported before calling TapPay.
- Return typed failures and a nonblank prime with optional provider metadata.
  Bind iOS Apple Pay completion to the originating attempt.
- Reject expired direct-entry cards, blank results and overlapping requests.
  Quarantine late Web callbacks and stale native results.
- Update the sandbox example, migration instructions and regression coverage.

## 0.4.0

- Add three unstyled TapPay Web fields, a shared controller, per-field
  validation and a single prime result with optional last four digits and device ID.
- Load TPDirect v5.27.0 automatically and reuse a host-managed Web SDK.
- Breaking change for Web callers — use hosted fields for all card entry.
  Raw card arguments are rejected. Native direct card tokenization is preserved.
- Connect the iOS Apple Pay channel, including reporting the server's decision.
- Handle Google Pay cancellation, concurrent requests and activity changes.
  Use `isShippingAddressRequired` for the Android address option.
- Package one Android AAR and remove the plugin's phone-state permission.
- Require Dart 3.4 and Flutter 3.22. Android builds use Java 17, compileSdk 36
  and minSdk 23. Review the host setup in the README before upgrading.
- Use build-time sandbox settings in the example and omit primes from diagnostics.

## 0.3.1

- chore: Rename package and README for flutter_tappay_sdk_spaceshare.
- fix: Make the web implementation compile with Flutter web registration.
- fix: Add cross-platform guards without importing `dart:io` into web builds.
- test: Restore package tests with method-channel coverage.

## 0.3.0

- fix: Resolve compilation issues by adding TPDirect.xcframework and TPDirectResource to flutter_tappay_sdk.podspec

## 0.2.0

- feat: Support downgraded to Dart 2.17.0

## 0.1.1

- fix: Fix iOS `CartItem.price` type. (from `int` to `double`)

## 0.1.0

- Add support for Apple Pay.
- Add support for Google Pay.
- Add support for DirectPay.

## 0.0.1

- Initial release.
