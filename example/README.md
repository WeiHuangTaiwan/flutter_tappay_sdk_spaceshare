# TapPay sandbox example

This app demonstrates hosted Web fields, native card tokenization, Android
Google Pay and iOS Apple Pay. It starts with payments disabled when settings
are missing. It discards the prime and has no payment backend.

From `example/`, supply your own sandbox client settings from environment
variables in your shell.

```sh
flutter pub get
flutter run -d chrome \
  --dart-define=TAPPAY_APP_ID="$TAPPAY_APP_ID" \
  --dart-define=TAPPAY_APP_KEY="$TAPPAY_APP_KEY"
```

For Android or iOS, use your device ID in place of `chrome`. Add
`--dart-define=TAPPAY_MERCHANT_NAME="$TAPPAY_MERCHANT_NAME"` and
`--dart-define=WALLET_AMOUNT_TWD="$WALLET_AMOUNT_TWD"` (positive integer)
to enable the wallet button. For Apple Pay also provide
`--dart-define=APPLE_MERCHANT_ID="$APPLE_MERCHANT_ID"` and configure the
matching Apple Pay capability in Xcode. Follow the [host app setup](../README.md)
and use a supported test device. This example closes Apple Pay as unpaid.

Use sandbox test cards only. The native test button uses a public test
fixture. The Web demo places the three hosted fields in Flutter decorations.
All layout is in [lib/main.dart](lib/main.dart). Build-time settings are
visible to the client. Keep server credentials out of the app.

## Offline tests

Run these commands at the repository root. The Chrome tests use a local SDK
stand-in and require no TapPay account.

```sh
flutter pub get
flutter analyze
flutter test
flutter test --platform chrome test/hosted_fields_test.dart
cd example
flutter test
flutter build web --release
```
