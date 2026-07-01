# reflect_sdk

Reflect MMP SDK for Flutter — mobile attribution, event tracking, deep linking,
and SKAN support for iOS and Android.

## What's new in 1.6.0

Adversarial-audit fixes — several silently lost data:

- **Revenue is no longer NULL.** `trackPurchase`/`trackSubscription` now send
  `revenue`/`currency`/`transaction_id`/`product_id` at the top level (the server
  reads them as columns) — previously they rode only in `properties.price` and
  every Flutter purchase landed with `revenue_usd = NULL`.
- **Session tracking** — fires `session_start` / `session_end` (with
  `session_length_ms`) on foreground/background, feeding the engagement reports
  (session count, active time, retention) that were previously empty.
- **`trackAdRevenue(AdRevenueParams)`** — fires `_ad_impression` with top-level
  revenue + `ad_network`/`ad_placement` for mediation ad-revenue / eCPM reports.
- **`screen_density` is now DPI** (not the raw scale multiplier), matching every
  other Reflect SDK.
- **Geo** — `device.country`, `mcc`, `mnc` added (install reports group by
  country, which was blank for every install); `total_ram_mb` added.
- **iOS correctness** — UIKit / ATT / IDFA are read on the main thread and cached
  (they were read off-thread in the background device builder).
- **Consent** — `setConsent(true)` after a denial now re-enables ad-id; new
  `ReflectConfig(initialConsent: 'denied')` suppresses `android_id`/`app_set_id`/
  `idfv` on the very first events for CMP-gated apps.
- Store purchase fields (`purchaseToken`/`orderId`/`signature`/`salesRegion`) +
  per-event `deduplicationId` added for server-side verification & dedup.

## What's new in 1.5.0

**Server-resolved data flows back to the app** (mirrors the Unity SDK, using the
existing server endpoints):

- **Deferred deep links.** On first launch the SDK calls `POST /deeplink/resolve`
  and emits the resolved link on `Reflect.onDeepLink` with `isDeferred = true` —
  so an install → store → open recovers the original deep-link / campaign context
  even when there was no direct launch link. (Previously the endpoint existed but
  the SDK never called it.)
- **Attribution callback.** When `ReflectConfig.signingSecret` is set, the SDK
  polls `GET /attribution/check` (HMAC-signed) once per session and pushes
  network / campaign / click via the new `Reflect.onAttributionChanged` stream,
  and persists it so `Reflect.getAttribution()` actually returns data (it was
  previously always `null`). Without a `signingSecret`, deferred deep links still
  work; only the attribution callback is disabled.

```dart
await Reflect.initialize(ReflectConfig(
  appKey: 'YOUR_APP_KEY',
  signingSecret: 'YOUR_APP_SECRET', // enables attribution surfacing
));
Reflect.onAttributionChanged.listen((a) => print('source: ${a.partner} / ${a.campaign}'));
Reflect.onDeepLink.listen((d) { if (d.isDeferred) router.go(d.path!); });
```

## What's new in 1.4.0

**Reliability: events are never lost.** The SDK now matches Adjust's transport
guarantees with a durable, persistent event queue:

- **On-disk queue.** Every event is written to disk *before* any network attempt
  and removed only on a successful (2xx) send. App kill, crash, OOM, reboot, or a
  dead network no longer lose events — the queue is re-read and re-sent on the
  next launch. (Previously every send was fire-and-forget; a failed or
  interrupted request dropped the event silently — including the cold-start
  `app_install`/`app_open` on a flaky first launch.)
- **Retry with exponential backoff + jitter**, capped at 1h, with response
  classification: 2xx → delete; `429`/`408`/`5xx`/network/timeout → keep & retry
  (honoring the `Retry-After` header); other `4xx` → drop (permanent).
- **Offline buffering + drain-on-reconnect.** Events queue while offline and
  flush automatically when connectivity returns (Android `ConnectivityManager` /
  iOS `NWPathMonitor`). `flush()` now forces an immediate drain.
- Retries replay the same `event_id`, so the server deduplicates — no
  double-counting.

## What's new in 1.3.0

This release brings the Flutter SDK up to the data-collection level of the
Reflect Unity SDK (v2.2.0) — the parity target measured against Adjust's SDK:

- **First-open install tracking.** The SDK now fires `app_install` on the first
  launch (in addition to `app_open`), so installs appear in the dashboard and
  trigger attribution. Previously only `app_open` was sent — installs were
  invisible.
- **Deterministic attribution.**
  - Android: collects the **Play Install Referrer** (adds the
    `com.android.installreferrer` dependency) and forwards it so the server can
    recover the `click_id` baked into your tracking link — turning would-be
    organic installs into properly-credited ones. A 4 s timeout guarantees the
    install is never lost if the referrer service is slow.
  - iOS: collects the **AdServices** attribution token (Apple Search Ads, iOS
    14.3+) as the deterministic analog.
- **Richer device snapshot** — device type, brand/hardware, screen, UI mode,
  CPU arch, connection type, carrier, app version + build, install source,
  first-install/last-update time, Android ID, **App Set ID** (Android);
  hardware model, screen, bundle version, **ATT status** (iOS). These map to the
  promoted server columns used by the reporting dashboards.
- **Envelope signals** — `app_version`, `environment` (production/sandbox),
  `consent_state`, `push_token`, real `is_foreground` (true foreground/background
  state, not hardcoded), `ff_coppa`, `third_party_sharing`, and
  `external_device_id` are now sent on every event.
- **New parity APIs** — `setExternalDeviceId(id)`, `setThirdPartySharing(bool)`,
  and `ReflectConfig(coppaCompliant: true)` for child-directed apps.
- **Consent + push fixes** — `setConsent()` and `registerPushToken()` are now
  handled natively (they previously threw `MissingPluginException`).
- The SDK posts to the canonical unsigned `/event/batch` endpoint directly.

- **China-market IDs (opt-in, Android)** — `ReflectConfig(collectImei: true)` and
  `collectOaid: true` collect IMEI/MEID (Adjust's `AdjustImei`) and OAID via the
  MSA SDK (`AdjustOaid`). Both are off by default and consent-gated. IMEI needs
  the host app to add `<uses-permission android:name="android.permission.READ_PHONE_STATE"/>`
  and is blocked by the OS on Android 10+; OAID no-ops unless the `com.bun.miitmdid`
  SDK is bundled. Only enable these if you ship to Chinese stores and have declared
  the collection.

> Data-collection parity vs Adjust's Flutter SDK is now at the same level as the
> Reflect Unity SDK (including opt-in China IDs). The only remaining Adjust-only
> signals are niche multi-store/preinstall referrer sources and a few telemetry
> counters.

No API changes are required — existing integrations keep working; the new data
flows automatically. To mark a build as test traffic, pass
`ReflectConfig(appKey: ..., environment: 'sandbox')`.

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
