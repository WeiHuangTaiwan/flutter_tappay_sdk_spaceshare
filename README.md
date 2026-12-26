# flutter_tappay_sdk_spaceshare

A community Flutter plugin for TapPay, maintained by SpaceShare Limited. TapPay
provides the underlying SDKs. This independent package handles client-side
tokenization. Your app owns the checkout design and your server processes payments.

| Platform | Card entry | Wallet |
| --- | --- | --- |
| Web | Three individually placed TapPay Fields | Outside this plugin |
| Android | Native card validation and tokenization | Google Pay |
| iOS | Native card validation and tokenization | Apple Pay |

## Install

Use Flutter 3.22 or later and Dart 3.4 or later. For reproducible builds, replace
`main` with a tested commit SHA and commit the app's lockfile.

```yaml
dependencies:
  flutter_tappay_sdk_spaceshare:
    git:
      url: https://github.com/WeiHuangTaiwan/flutter_tappay_sdk_spaceshare.git
      ref: main
```

```dart
import 'package:flutter_tappay_sdk_spaceshare/flutter_tappay_sdk_spaceshare.dart';
```

See the [sandbox example](example/README.md) for a runnable app. Provide the
TapPay client App ID and App Key for the selected environment from your app.

## Web card fields

Create one controller in the checkout's `initState` and call `fields.dispose()`
when leaving the checkout. Keep the controller and the field keys stable while
the user types. The page supports one active group of three fields.

```dart
fields = TapPayWebFieldsController(
  appId: appId,
  appKey: appKey,
  isSandbox: true,
  onValidityChanged: (valid) {
    if (mounted) setState(() => canSubmit = valid);
  },
  onLoadError: showCheckoutError,
);
```

Place each field in a box with finite width and height. Here the app chooses a
column and a row. The three widgets add no padding, borders, backgrounds, labels,
icons or cardholder name. Use a regular app text field for the name.

```dart
Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    SizedBox(
      height: 38,
      child: TapPayCardNumberField(
        controller: fields,
        placeholder: 'Card number',
        style: const TextStyle(fontSize: 16, color: Color(0xff182034)),
      ),
    ),
    Row(
      children: [
        Expanded(child: SizedBox(
          height: 38,
          child: TapPayExpiryField(controller: fields, placeholder: 'MM / YY'),
        )),
        Expanded(child: SizedBox(
          height: 38,
          child: TapPaySecurityCodeField(controller: fields, placeholder: 'CVC'),
        )),
      ],
    ),
  ],
)
```

Use `fields.canGetPrime` to enable submission and `onStatusChanged` for inline
errors. `status.number`, `status.expiry` and `status.ccv` carry TapPay's codes
(`0` valid, `1` empty, `2` invalid, `3` editing). Full card data stays inside
the hosted iframes. No DOM selectors or app-side JavaScript calls are needed.

On confirmation, disable the submit button through the whole backend request.
The app supplies `submitOrder` and handles failures.

```dart
if (!fields.canGetPrime || submitting) return;
setState(() => submitting = true);
try {
  final TapPayWebPrimeResult token = await fields.getPrime();
  await submitOrder(
    prime: token.prime,
    cardholderName: nameController.text,
    deviceId: token.deviceId,
  );
} finally {
  if (mounted) setState(() => submitting = false);
}
```

- `prime` is a one-time token. `cardLastFour` preserves leading zeros.
  `cardLastFour` and `deviceId` are empty strings when unavailable.
- Calls made before validation, during another request or after detachment fail
  with `StateError`. `TapPayWebPrimeException` includes a provider status when
  available. Handle request timeouts separately. Never log payment payloads.
- `placeholder` defaults to an empty string. Supported `TextStyle` values are
  `fontFamily`, `fontSize`, `fontWeight`, `fontStyle`, `height` and `color`.
  TapPay applies these at setup. To change the configuration or retry a load
  failure, dispose the old controller and mount a new one. This clears input.
  Fonts inside an iframe depend on the browser and TapPay's
  [supported styles](https://docs.tappaysdk.com/tutorial/zh/reference.html).
- The plugin loads [TPDirect v5.27.0](https://github.com/TapPay/tappay-web-example/releases/tag/v5.27.0)
  with subresource integrity when all fields mount. An existing host-managed
  SDK takes precedence. Avoid a second script or a separate `card.setup` call.
  Configure your site's content security policy for TapPay scripts, frames
  and requests as described in the [Web guide](https://docs.tappaysdk.com/tutorial/zh/web/front.html).
- Migrating from 0.3.x? Web requests with raw card arguments now fail. Use the
  controller for new checkouts. Apps managing their own TapPay Fields can
  still call `setupWebSDK` and `getWebPrime` for a token string.

## Native initialization

Initialize the native SDK before using cards or wallets. Check all result
objects for `success == true` and handle cancellation, exceptions and timeouts.

```dart
final sdk = FlutterTapPaySdk();
final init = await sdk.initTapPay(appId: appId, appKey: appKey, isSandbox: true);
if (init?.success != true) return;
```

For native card payments use `isCardValid` and `getCardPrime` with `cardNumber`,
`dueMonth`, `dueYear` and `cvv`. Use two digits for the month and year. Keep
sensitive values out of logs and persistent state.

### Android Google Pay

- Use Java 17, Android SDK 36, minSdk 23 or higher and
  `android.enableJetifier=true`. The plugin exposes its bundled TapPay AAR
  via a local Ivy repository restricted to the TapPay module. Allow project
  repositories in Gradle. Remove any duplicate AAR from the host project.
- The [example manifest](example/android/app/src/main/AndroidManifest.xml)
  shows how to resolve a library label conflict with `tools:replace="android:label"`.
  The plugin registers the Google Pay metadata and activity result listener.
- Complete [TapPay Google Pay setup](https://docs.tappaysdk.com/google-pay/zh/front.html)
  for the host app. Reinitialize Google Pay if the Android activity is recreated.

```dart
final ready = await sdk.initGooglePay(merchantName: merchantName);
if (ready?.success != true) return;
final result = await sdk.requestGooglePay(price: total, currencyCode: 'TWD');
if (result?.success == true && result?.prime?.isNotEmpty == true) {
  await payOnServer(result!.prime!);
}
```

Only request contact information you need. TapPay Android 3.9.1 supports
`isShippingAddressRequired`. The deprecated Android `isBillingAddressRequired`
argument also requests shipping information. Both default to off.

### iOS Apple Pay

Use CocoaPods for the bundled iOS SDK. Configure the Apple Pay capability,
Apple Merchant ID, signing and certificate in the host app and
[TapPay Portal](https://docs.tappaysdk.com/apple-pay/zh/portal.html).
Pass the Apple Merchant ID matching the entitlements to `initApplePay`.
See [TapPay's Apple Pay guide](https://docs.tappaysdk.com/apple-pay/zh/front.html).

```dart
final ready = await sdk.initApplePay(
  merchantId: appleMerchantId,
  merchantName: merchantName,
);
if (ready?.success != true) return;
final result = await sdk.requestApplePay(
  cartItems: [CartItem(name: itemName, price: total)],
  countryCode: 'TW',
  currencyCode: 'TWD',
);
if (result?.success != true || result?.prime?.isNotEmpty != true) return;
var paid = false;
try {
  paid = await payOnServer(result!.prime!);
} finally {
  await sdk.applePayResult(result: paid);
}
```

Send line items with a positive total. The SDK adds the total automatically.
After receiving a prime, report the backend decision once, including failure.
The plugin closes the sheet as unpaid after 90 seconds without a decision.
Reconcile ambiguous network outcomes with your server before retrying.

## Server boundary

Send the prime promptly to your own authenticated backend over HTTPS.
Keep TapPay's `partner_key` and payment `merchant_id` on the server. Have the
server verify the order, amount, currency and payment status and prevent duplicate
charges. Only the server can confirm payment. See the
[TapPay backend API](https://docs.tappaysdk.com/tutorial/zh/back.html).
