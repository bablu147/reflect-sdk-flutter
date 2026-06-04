# reflect_sdk

Reflect MMP SDK for Flutter — mobile attribution, event tracking, deep linking,
and SKAN support for iOS and Android.

## Install

Add the dependency to your `pubspec.yaml`:

```yaml
dependencies:
  reflect_sdk:
    git:
      url: https://github.com/bablu147/reflect-sdk-flutter
```

Then run `flutter pub get`.

## Quick start

Initialize the SDK once at startup, then track events:

```dart
import 'package:reflect_sdk/reflect_sdk.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Reflect.initialize(ReflectConfig(appKey: 'YOUR_APP_KEY'));

  // Track a named event with optional properties.
  Reflect.trackEvent('level_complete', properties: {'level': 5});

  runApp(const MyApp());
}
```

## Identify with email — `setEmail` / `clearEmail`

`setEmail` associates the current user with their email so events carry an
`email` attribute. This powers email-based attribution and improves
Conversions API (CAPI) match quality.

```dart
// After the user signs in / you learn their email.
await Reflect.setEmail('jane@example.com');

// On logout.
await Reflect.clearEmail();
```

Important details:

- **Pass the RAW email.** Do not hash, lowercase, or normalize it yourself —
  the server hashes the email on ingest. Sending it raw lets the server apply
  the correct normalization for CAPI matching.
- **Consent-gated.** The email is attached to events **only when consent is not
  denied**. After `Reflect.setConsent(false)`, the sticky email is omitted from
  outgoing events until consent is granted again.
- **Sticky.** Once set, the email rides on every subsequent event as `email`
  until you call `clearEmail()`. A per-event `properties['email']` takes
  precedence over the sticky value for that single event.
- **GDPR.** `deleteUserData()` clears the sticky email along with other local
  identity state.

## License

Proprietary. See your Reflect agreement for terms.
