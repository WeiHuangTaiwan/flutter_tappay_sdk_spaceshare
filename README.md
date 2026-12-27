# flutter_tappay_sdk_spaceshare

A community Flutter plugin maintained by SpaceShare Limited. Version 0.5.0
exposes three controllers for obtaining single-use TapPay primes. Your app
owns the checkout. Your backend decides whether an order is paid.

| Platform | Credit card | Apple Pay | Google Pay |
| --- | --- | --- | --- |
| Web | TapPay hosted fields | Payment Request API | TPDirect Google Pay |
| iOS | Direct entry or opt-in `TPDForm` | Native sheet and completion handle | Unsupported |
| Android | Direct entry or opt-in `TPDForm` | Unsupported | Native sheet |

These are integration paths. Check merchant eligibility and test each enabled
route on an eligible device before rollout. The two unsupported combinations
throw `TapPayError.unsupportedPlatform` before any provider call. There is no
automatic browser fallback.

## Start a checkout

Use Flutter 3.22 or later with Dart 3.4 or later. Pin the package to a tested
Git commit in the consuming app and commit its lockfile. For a local checkout
use a path dependency pointing at this directory. All methods share one import.

```dart
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare.dart';

final config = TapPayConfig(
  appId: clientAppId,
  appKey: clientAppKey,
  isSandbox: true,
);
```

Choose the environment explicitly. Use the client App Key for the registered
bundle ID, Android application ID or Web origin. Keep the partner key and
server merchant credentials on the backend.

- Constructing a controller, reading `isAvailable` and calling `prepare`
  display nothing. The plugin supplies no widgets, styles, buttons or routes.
- Call `attach` for Web fields or `attachNativeForm` for native fields.
  Only a wallet `getPrime()` can start wallet authorization.
  Set `allowProviderUI: false` to block provider UI. Web methods and native
  wallets then report `unavailable` during preparation. Native card preparation
  and direct entry still work, but `attachNativeForm` reports `unavailable`.
- Keep one controller per method, share a configuration and await preparation
  sequentially. `isAvailable` reflects the last successful preparation.
  Availability can change while the checkout is open.
- Dispose every controller when leaving checkout. On Web, reload the page
  before changing the credentials or environment.

## Credit card

### Web

Use the app's platform views to create three distinct empty, connected HTML
`div` elements with finite dimensions. Keep the elements and controller
stable while the buyer types. The [example](example/lib/main.dart) uses
`HtmlElementView.fromTagName` and [waits for DOM attachment](example/lib/hosts_web.dart).

```dart
final card = CreditCardController(config, onStatusChanged: onCardStatus);
await card.prepare();
await card.attach(WebCardFields(
  number: numberDiv,
  expiry: expiryDiv,
  ccv: securityCodeDiv,
));

// In the app's submit handler
if (card.canGetPrime) {
  final result = await card.getPrime();
  await sendToBackend(result.prime);
}
```

`CardStatus` reports `number`, `expiry` and `ccv` codes. Zero means valid,
one empty, two invalid and three editing. Gate submission on `canGetPrime`.
The plugin rejects raw card input on Web. Call `detach()` before removing
the hosts. `dispose()` also detaches and invalidates late results.

The adapter loads [TPDirect Web](https://docs.tappaysdk.com/tutorial/zh/web/front.html)
v5.27.0 with integrity `sha256-Y5DT7PyroMWbvhccTEqrBQ5j4F4Lmf7mkRi6OdK6evM=`.
It reuses a host-loaded SDK if present. In that case the host controls its
version and integrity. Let the controller own setup and callbacks for the page.

### iOS and Android with TapPay's native form

Use this option to let TapPay collect the card number, expiration date and
security code within **one native platform view**. The app owns the view's
placement and the submit button. The native SDK owns the input controls.
Only field status and the tokenization result cross into Dart.

1. Keep one `CreditCardController` for the checkout. Pass `onStatusChanged`
   to refresh the app's validation state. Await `card.prepare()` before
   building the host.
2. Create an empty [iOS platform view](https://docs.flutter.dev/platform-integration/ios/platform-views)
   or [Android platform view](https://docs.flutter.dev/platform-integration/android/platform-views).
   Give it finite dimensions. Use the ID supplied by Flutter to attach the
   form. The [sandbox example](example/lib/main.dart) handles view replacement,
   attachment errors and the app's opt-in switch.

```dart
// In the host app, after successful preparation on iOS or Android.
const type = CreditCardController.nativeFormViewType;
Future<void> attach(int viewId) async {
  try {
    await card.attachNativeForm(viewId);
  } on TapPayException catch (error) {
    handleFormError(error.code);
  }
}

final host = SizedBox(
  width: 320,
  height: 120,
  child: defaultTargetPlatform == TargetPlatform.iOS
      ? UiKitView(viewType: type, onPlatformViewCreated: attach)
      : AndroidView(viewType: type, onPlatformViewCreated: attach),
);
```

3. Check `card.canGetPrime` in the submit handler. Call `getPrime()` without
   a `CardInput`. The native adapters use `TPDCard.setup(form)` and
   `getPrime()` as described in TapPay's [iOS](https://docs.tappaysdk.com/tutorial/zh/ios/front.html)
   and [Android](https://docs.tappaysdk.com/tutorial/zh/android/front.html) guides.

```dart
if (card.canGetPrime) {
  final result = await card.getPrime();
  await sendToBackend(result.prime);
}
```

4. Call `card.detach()` before replacing the view or switching to direct
   entry. Only one form can be attached at a time. A detached form can no
   longer update status or return a prime. Await `card.dispose()` when done.

The form uses TapPay's own validation. Its ready flag only indicates that
tokenization can be requested. Direct `validate(input)` and `getPrime(input)`
are rejected while a form is attached.

**Expiry validation.** On iOS the plugin checks the month and year locally
when the form updates and again at submission. Neither value enters Dart.
The bundled Android SDK 3.9.1 exposes only form status codes and can mark a
past expiry month as valid. Handle provider and backend rejections even when
`canGetPrime` is true.

### iOS and Android with direct entry

Use only where your merchant configuration and card-data handling permit
direct entry. This remains the default native card path and uses the bundled
`createToken` APIs. It creates no provider form.

```dart
final card = CreditCardController(config);
try {
  await card.prepare();
  final input = CardInput(
    cardNumber: digits, dueMonth: mm, dueYear: yy, cvv: securityCode,
  );
  if (await card.validate(input)) {
    final result = await card.getPrime(input);
    await sendToBackend(result.prime);
  }
} finally {
  await card.dispose();
}
```

Use digits only and two-digit month and year. The current month is valid
through its last day. Do not log or persist card input, provider responses,
device identifiers or primes.

## Wallets

Provide the final order before enabling the app's approved wallet button.
Prepare again whenever the amount, currency or merchant changes. Contact and
address collection are off.

```dart
final apple = ApplePayController(config);
await apple.prepare(WalletOrder(
  merchantId: appleMerchantId,
  merchantName: storeName,
  amount: finalAmount,
  label: orderLabel,
  currencyCode: 'TWD',
  countryCode: 'TW',
));

// Invoke this directly from the app's Apple Pay button.
Future<void> onApplePayPressed() async {
  final result = await apple.getPrime();
  var paid = false;
  try {
    paid = await confirmOnBackend(result.prime);
  } finally {
    await result.applePayCompletion?.complete(paid: paid);
  }
}
```

On iOS, keep the controller alive through the server response and call
`complete` once on that result's handle. The handle cannot finish another
sheet. Disposal or expiration closes an outstanding decision as unpaid.
The native decision timeout is 90 seconds. Reconcile unknown outcomes with
the backend before retrying. Web Apple Pay has no separate completion handle.

```dart
final google = GooglePayController(config);
await google.prepare(WalletOrder(
  merchantId: googleWebMerchantId,
  merchantName: storeName,
  amount: finalAmount,
  label: orderLabel,
));

// Invoke this directly from the app's Google Pay button.
Future<void> onGooglePayPressed() async {
  final result = await google.getPrime();
  await sendToBackend(result.prime);
}
```

- **Web** requires a secure origin and supported browser. Complete
  [Apple domain registration](https://docs.tappaysdk.com/apple-pay/en/portal.html)
  and use the Apple Merchant ID. For Google Pay the adapter loads Google's
  `pay.js`. Google Web merchant ID is optional in sandbox and required in
  production. Start authorization in the user gesture, before any asynchronous
  work. See [TapPay browser compatibility](https://docs.tappaysdk.com/google-pay/en/reference.html#sdk-compatibility)
  and [Google button requirements](https://developers.google.com/pay/api/web/guides/brand-guidelines).
- **iOS** uses CocoaPods with TPDirect 2.17.0. Configure Apple Pay entitlement,
  matching merchant ID, signing, certificates and TapPay Portal settings.
  See the [Apple Pay guide](https://docs.tappaysdk.com/apple-pay/en/front.html).
- **Android** bundles TPDirect 3.9.1. Use Java 17, compile SDK 36, minimum
  SDK 23 and `android.enableJetifier=true`. Allow the plugin's restricted
  local Ivy repository. Remove duplicate AARs. See the [example manifest](example/android/app/src/main/AndroidManifest.xml)
  for label conflicts and the [Google Pay guide](https://docs.tappaysdk.com/google-pay/zh/front.html)
  for onboarding. Re-prepare after activity recreation. Android uses the
  merchant name and does not need the Google Web merchant ID.

## Results and failures

`TapPayPrime` contains a nonblank `prime`, `method`, `attemptId`, optional
`cardLastFour` as text, optional `deviceId`, and the iOS-only completion
handle. Send the prime promptly to an authenticated backend over HTTPS.
[TapPay's backend guide](https://docs.tappaysdk.com/tutorial/en/back.html)
describes a single-use prime lifetime of 90 seconds. The server must verify
the order, amount, currency and final status and prevent duplicate charges.

Catch `TapPayException`. Its `code` is one of `unsupportedPlatform`,
`unavailable`, `invalidConfiguration`, `invalidInput`, `busy`, `cancelled`,
`timedOut`, `providerFailure` or `disposed`. A numeric provider `status`
may be available. The SDK excludes free-form provider messages. On Web a
timed-out request keeps its callback reserved until the original reply arrives.
If it never arrives, reload the page before retrying. Discard expired attempts.

## Migration from 0.4.0

This is a breaking release. Migrate callers before changing the dependency pin.

| Previous integration | Replacement |
| --- | --- |
| Platform imports and separate setup calls | Public import, `TapPayConfig` and controller `prepare` |
| Web controller and three exported field widgets | App-owned containers and `CreditCardController.attach` |
| Separate native, Web and universal card methods | `CreditCardController.getPrime` |
| Card validation and device lookup | `validate`, `status`, `canGetPrime` and result metadata |
| Wallet requests and global Apple result | Wallet `getPrime` and attempt-bound `applePayCompletion` |
| Cardholder-only prime, version query and extra mappings | Removed |

For setup, test commands and a sandbox checklist see the
[example guide](example/README.md).
