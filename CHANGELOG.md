# Changelog

## 1.7.2

**Privacy release — upgrade is strongly recommended.**

- **The Android core now carries the privacy engine.** Every release up to and
  including `1.7.1` pinned `com.github.bablu147:reflect-android:1.0.0`, an AAR
  containing only `ReflectBridge.kt` and `ReflectCore.kt` — none of
  `PrivacyTransportGate`, `PrivacyFailClosedState`, `PrivacyDeleteState` or
  `AttributionRetention`. Published Flutter apps on Android were therefore running
  without the transport gate, the fail-closed posture, the deletion journal, or the
  90-day click-context retention. Now `1.1.0`, which is a floor — do not downgrade.
- **The plugin could never build against the published core.** Its 7-provider
  `<queries>` block collided with the core AAR's identical list, because AGP keys
  `<queries><provider>` by `android:name` — which none of them have — so all
  collapse to one merge key and are compared pairwise. Invisible inside the
  monorepo, where the core is source and contributes no manifest. Fixed with
  `tools:replace`.
- **`X-Reflect-Platform` reports the real platform.** Both shared cores hard-coded
  `"flutter"`, so *every* SDK on them — Unity and React Native included — was
  recorded as Flutter. Fixed in the cores; this release picks it up.
- README rewritten for the JitPack repository step: a plugin cannot inject it, and
  the previous instructions named a `settings.gradle` block that does not exist in
  the modern Kotlin-DSL template. Both forms are now documented, and the example
  app declares it.
- `LICENSE` added. Wire brand moves to `flutter-1.7.2` in lockstep.

**iOS needs no action:** the podspec's `~> 1.1` constraint resolves to
`ReflectCore 1.1.1` automatically. Run `pod update ReflectCore` if your lockfile
pins an older patch.

## 1.7.1

Rebuilt onto the shared `ReflectCore` engine — the same native core the React
Native and Unity SDKs use. HMAC-signed ingest, durable offline queue, batching,
response-driven retry, dedup, deferred deep links and attribution all live in the
core; the Dart layer forwards to `core.handle(...)`.
