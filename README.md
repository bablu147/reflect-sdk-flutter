# reflect_sdk

Reflect MMP SDK for Flutter — mobile attribution, event tracking, deep linking,
and SKAdNetwork / AdAttributionKit support for iOS and Android.

**Architecture (v1.7):** a thin Dart + native bridge over the **shared `ReflectCore`
engine** — the exact same Kotlin (`reflect-android`) and Swift (`reflect-ios`) native
core the Reflect React Native and Unity SDKs use. All SDK logic (sessions, durable
on-disk queue, **HMAC-signed ingest**, batching, response-driven retry, client-side
dedup, device signals, deferred deep links, attribution, SKAN, ATT/consent) lives in
the core; the Dart layer only forwards each call over a method channel to
`core.handle(...)`. (1.6.0 and earlier were a standalone Dart + native
re-implementation that posted **unsigned** events — 1.7.0 is a native rewrite onto
the shared core; the public Dart API stays backward-compatible and gains new methods.)

## What's new in 1.7.0

**Rebuilt onto the shared `ReflectCore`.** The plugin is now a thin wrapper with the
same transport, signing, queue, and attribution logic as the Reflect React Native and
Unity SDKs:

- **HMAC-signed ingest.** New/default mobile apps use server policy `shared_hmac`,
  so `signingSecret` is required. When configured, every batch is
  HMAC-SHA256 signed (`X-Reflect-Signature` / `X-Reflect-App-Key` /
  `X-Reflect-Signature-Version`) and posted to the authenticated `/event` endpoint;
  without a secret it falls back to the unsigned `/event/batch`, which is accepted
  only for an app explicitly configured as `legacy_unsigned`. The HTTP transport
  now lives entirely in the native core — the Dart layer no longer posts events
  itself. (Previously the SDK always posted unsigned.)
- **Shared native core, versioned.** Android resolves the core from JitPack
  (`com.github.bablu147:reflect-android:1.1.0`); iOS from the `ReflectCore` pod
  (`~> 1.1`, resolving to `1.1.1`). Inside the Reflect monorepo both build from `../../reflect-android` and
  `../../reflect-ios` source — no publish step. See
  [How the native core is distributed](#how-the-native-core-is-distributed).
- **Expanded API surface.** Running on the shared core, the SDK gains these methods in
  addition to the existing track / consent / deep-link API:
  - **Purchases & revenue:** `verifyPurchase`, `verifyAndTrackPurchase`,
    `trackAdRevenue`
  - **Identity & properties:** `setUserId` / `clearUserId`, `setUserProperties`,
    `setGlobalProperty` / `unsetGlobalProperty` / `clearGlobalProperties`
  - **Partner params & sharing:** `setPartnerParameter` / `unsetPartnerParameter` /
    `clearPartnerParameters`, `setPartnerSharing`
  - **Consent & privacy:** `setAdvertisingConsent`, `getConsent`, `setAudience`,
    `setExternalDeviceId`, `requestIosTracking` (ATT)
  - **Attribution & deep links:** `getInstallUuid`, `getAttributionWithTimeout`,
    `getInitialDeepLink`, `resolveDeepLink`, `handleDeepLink`, `getLastDeepLink`
  - **iOS SKAN:** `updateConversionValue`
  - **Push & integrity:** `setPushToken`, `setIntegrityToken`
  - **Lifecycle & ops:** `setEnabled` / `isEnabled`, `setOfflineMode`, `flush`,
    `debugSnapshot` (+ the `ReflectDebugOverlay` widget), and the synchronous
    `sdkVersion` / `isInitialized` getters
- **Upgrade-safe.** The `install_uuid` is preserved across the rebuild (the core reads
  the same storage key the pre-1.7 plugin used), so upgrades are not counted as
  reinstalls.

Existing integrations keep working — rebuild the app and the shared-core architecture
and signed transport apply automatically. The runtime `sdk_version` is now
`flutter-1.7.0`.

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
- **Consent** — denial erases queued measurement data and local identifiers and
  drops new measurement events until `setConsent(true)`. The
  `ReflectConfig(initialConsent: 'denied')` option applies that fail-closed gate
  before first-open collection for CMP-gated apps.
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

**Reliability: accepted events survive transport failure.** While measurement is
enabled and consent is granted, the SDK uses a durable, persistent event queue:

- **On-disk queue.** Every accepted event is written to disk *before* any network
  attempt and removed only on a successful (2xx) send. App kill, crash, OOM, reboot, or a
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
- **Privacy stops are destructive, not offline buffering.** Consent denial,
  `setEnabled(false)`, and `deleteUserData()` erase queued measurement events;
  new events are dropped while the corresponding privacy gate is closed.
- A denial or disable requested before `initialize()` is folded into native
  `initialConsent` / `initialEnabled`, so native automatic startup cannot race an
  older persisted grant. Pre-init grant/re-enable does not clear native tombstones.
- Retries replay the same `event_id`, so the server deduplicates — no
  double-counting.

## What's new in 1.3.0

This release brought the Flutter SDK up to the data-collection level of the Reflect
Unity SDK — the parity target measured against Adjust's SDK:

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
- Events are sent by the shared native core — HMAC-signed to `/event` when a
  `signingSecret` is set, otherwise to the unsigned `/event/batch`. *(As of the
  1.7.0 shared-core rebuild; 1.3.0 originally posted unsigned only.)*

- **China-market IDs (opt-in, Android)** — `ReflectConfig(collectImei: true)` and
  `collectOaid: true` collect IMEI/MEID (Adjust's `AdjustImei`) and OAID via the
  MSA SDK (`AdjustOaid`). Both are off by default and consent-gated. IMEI needs
  the host app to add `<uses-permission android:name="android.permission.READ_PHONE_STATE"/>`
  and is blocked by the OS on Android 10+; OAID no-ops unless the `com.bun.miitmdid`
  SDK is bundled. Only enable these if you ship to Chinese stores and have declared
  the collection.

> Data-collection parity vs Adjust's Flutter SDK is at the same level as the
> Reflect Unity SDK (including opt-in China IDs). The only remaining Adjust-only
> signals are niche multi-store/preinstall referrer sources and a few telemetry
> counters.

No API changes are required — existing integrations keep working; the new data
flows automatically. To mark a build as test traffic, pass
`ReflectConfig(appKey: ..., environment: 'sandbox')`.

## Install

> **Not on pub.dev.** `pubspec.yaml` carries `publish_to: none` while the release
> gates are open, so install from GitHub — the plugin is fully usable this way and
> resolves its native cores exactly as a pub.dev install would.

```yaml
dependencies:
  reflect_sdk:
    git:
      url: https://github.com/bablu147/reflect-sdk-flutter.git
      ref: v1.7.2          # always pin a tag; `main` moves
```

Then `flutter pub get`. **Android also needs the JitPack repository** — see
[How the native core is distributed](#how-the-native-core-is-distributed); a
plugin cannot add it for you.


> **Release gate:** this privacy-fixed wrapper and native core are source
> candidates. Existing Flutter tags still resolve native core `1.0.0`, which does
> not contain the containment guarantees documented here. Do not use an existing
> tag for the Phase-0 privacy release. Publish matching immutable Android/iOS core
> artifacts, pin a new wrapper tag to them, and pass the clean-consumer matrix
> before restoring a consumer install command. `dart pub publish --dry-run` is
> additionally blocked until the repository owner supplies the approved root
> `LICENSE` file; add `CHANGELOG.md` before publication as well.

Consumers must add the platform repository for the Android core. **A plugin cannot
do this for you** — the app's own repository block wins over anything the plugin
declares, so without this step the build fails with
`Could not find com.github.bablu147:reflect-android:1.1.0`, having searched only
`google`, `mavenCentral` and `download.flutter.io`.

**Where it goes depends on your app's template**, and getting this wrong is the
single most common integration failure:

- **Modern template** (Kotlin DSL — `android/build.gradle.kts`, and a
  `settings.gradle.kts` that contains only `pluginManagement`): add it to the
  root `allprojects` block.

  ```kotlin
  // android/build.gradle.kts
  allprojects {
      repositories {
          google()
          mavenCentral()
          maven { url = uri("https://jitpack.io") }   // com.github.bablu147:reflect-android
      }
  }
  ```

- **Older template** with a `dependencyResolutionManagement` block in
  `android/settings.gradle`: add it there instead.

  ```gradle
  dependencyResolutionManagement {
      repositories {
          maven { url 'https://jitpack.io' }   // com.github.bablu147:reflect-android
      }
  }
  ```

If you are unsure, put it in whichever file already lists `google()` and
`mavenCentral()` — that is the block that governs resolution. `example/android/`
shows the modern form.

The AAR brings its transitive deps (Play Install Referrer, App Set ID,
ads-identifier) and R8 consumer rules automatically.

**iOS also needs one line — the plugin cannot supply it.** The podspec declares
`ReflectCore ~> 1.1`, but **`ReflectCore` is not published on CocoaPods trunk**
(`trunk.cocoapods.org/api/v1/pods/ReflectCore` → 404). CocoaPods does not follow a
dependency to a git source on its own, so without this line `pod install` fails
with *"None of your spec sources contain a spec satisfying the dependency:
`ReflectCore (~> 1.1)`"*.

Add it to your app's `ios/Podfile`, inside the target:

```ruby
target 'Runner' do
  # … your existing pods …
  pod 'ReflectCore', :git => 'https://github.com/bablu147/reflect-ios.git', :tag => '1.1.1'
end
```

Then `cd ios && pod install`. `1.1.1` satisfies the plugin's `~> 1.1` constraint
and is the first core release that does not brand every event `flutter` on the
wire — do not pin `1.1.0` or `1.0.0`.

## Quick start

Initialize the SDK once at startup, then track events:

```dart
import 'package:reflect_sdk/reflect_sdk.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Reflect.initialize(ReflectConfig(
    appKey: 'YOUR_APP_KEY',
    signingSecret: 'YOUR_APP_HMAC_SECRET', // required for default/shared_hmac apps
  ));

  // Track a named event with optional properties.
  Reflect.trackEvent('level_complete', properties: {'level': 5});

  runApp(const MyApp());
}
```

Omit `signingSecret` only during a reviewed compatibility rollout for an app
explicitly configured as `legacy_unsigned`; the default `shared_hmac` policy rejects
unsigned traffic with `signature_required`. Inject the real value through ignored
local/CI configuration and never commit it.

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
- **Consent-gated and erased on withdrawal.** The email is accepted and attached
  only while consent is granted. `Reflect.setConsent(false)` immediately erases
  the Dart-side value, including when the native bridge rejects; set the email
  again after a later grant if the user still wants it associated.
- **Sticky.** Once set, the email rides on every subsequent event as `email`
  until you call `clearEmail()`, withdraw consent, delete the user data, or replace
  it. A per-event `properties['email']` takes precedence for that event.
- **GDPR.** `deleteUserData()` clears the sticky email along with other local
  identity state. Its final cleanup is generation-fenced: an older deletion
  completion cannot erase an email supplied after an explicit re-enable.

## How the native core is distributed

The SDK is a thin wrapper over the shared native engine, published from its own
public repos — the core is never copied into this SDK:

- **Android** → `com.github.bablu147:reflect-android` via **JitPack**
- **iOS** → the **`ReflectCore`** pod (source: `github.com/bablu147/reflect-ios`)

The Android build is **dual-mode**: inside the Reflect monorepo it compiles the core
from `../../reflect-android` source (instant, no publish step); as an installed
package it pulls the published JitPack AAR. The switch is automatic — the build
checks whether the core source directory exists (`coreSrcDir.exists()`), so there's
nothing to configure. The iOS podspec declares `ReflectCore` as a pod dependency; the
monorepo example overrides it with a local `:path` pod so it builds from `reflect-ios`
source.

The currently published `1.0.0` core predates the Phase-0 privacy containment and is
release-blocked. Releasing the source candidate means tagging matching Android/iOS
cores and bumping every wrapper to that exact version — **no copying**.

## License

Proprietary. See your Reflect agreement for terms.
