# TapPay sandbox example

The app owns the layout, controls and messages. It requests TapPay-hosted
fields on Web and offers an optional native TapPay form on iOS and Android.
It forces sandbox mode, discards every prime and reports iOS Apple Pay as
unpaid. There is no payment backend.

## Run

Keep settings in a private JSON file outside the repository. Values supplied
at build time can be extracted from the compiled app. Only use sandbox
client settings. Never use a partner key or commit the file.

```json
{
  "TAPPAY_APP_ID": 12345,
  "TAPPAY_APP_KEY": "replace-with-client-key",
  "TAPPAY_MERCHANT_NAME": "Example store",
  "WALLET_AMOUNT_TWD": 10,
  "APPLE_MERCHANT_ID": "merchant.example",
  "GOOGLE_MERCHANT_ID": ""
}
```

```sh
cd example
flutter pub get
flutter run -d chrome --dart-define-from-file=/absolute/path/to/settings.json
```

Use the registered origin. `localhost` and `127.0.0.1` may have different
TapPay permissions. For native testing use a registered sandbox application
ID or bundle ID in your test host, then replace `chrome` with its device ID.
The default example identifiers may return TapPay status 12.

- The first two settings enable cards. On Web, enter a TapPay sandbox test
  card in the three hosted fields. For native testing, follow the steps below.
- A merchant name and positive integer amount enable wallet preparation.
  Supply an Apple Merchant ID for Apple Pay. Google Web merchant ID is
  optional in sandbox. Configure the host and merchant as described in
  the [main guide](../README.md).
- For each eligible wallet, exercise cancellation and sandbox authorization
  on a supported signed device or browser with a sandbox account. A readiness
  check alone cannot verify a wallet prime. Use approved buttons in a live app.
- iOS Google Pay and Android Apple Pay should return `unsupportedPlatform`.
  No wallet sheet should appear during setup or for these combinations.
- Record platform, SDK versions, error code or success and cancellation behavior.
  Keep tokens, account identifiers, card data and client settings out of logs.

## Test both native card paths

1. Leave **Use native TapPay form** off and press **Test card prime**. The app
   passes the public sandbox fixture from [main.dart](lib/main.dart) directly
   to `getPrime(input)`. This is the default on iOS and Android.
2. Turn the switch on. After card preparation, the app creates a bounded
   `UiKitView` or `AndroidView` using `CreditCardController.nativeFormViewType`.
   The creation callback passes only the view ID to `attachNativeForm`.
3. Enter sandbox card details in the native `TPDForm`. Check that incomplete
   input keeps **Test card prime** disabled. Once `canGetPrime` is true, press
   the button. The app requests `getPrime()` without reading the card details.
4. Turn the switch off to detach and remove the form. Turn it back on to
   verify the new form starts empty and submission is disabled. If the form
   fails to attach, the app shows a status and waits for you to reset it.

## Automated checks

From the package root with Flutter, Chrome, Android SDK and Xcode installed,
run the applicable commands.

```sh
flutter pub get
flutter analyze
flutter test
flutter test --platform chrome
cd example
flutter test
flutter build web --release
flutter build apk --debug
(cd android && ./gradlew :flutter_tappay_sdk_spaceshare:testDebugUnitTest)
flutter build ios --simulator --debug
(cd ios && xcodebuild test -workspace Runner.xcworkspace -scheme Runner \
  -destination 'platform=iOS Simulator,id=YOUR_SIMULATOR_UDID' -only-testing:RunnerTests)
```

Browser tests use a local provider fixture. Native suites exercise validation,
platform channels, timeouts and callback ordering with simulated wallet results.
Run the manual sandbox checks separately.
