# Generated-only Android Flutter host source

This is a separate Android platform overlay and Dart entrypoint, not a second
native engine, Android compatibility renderer or a built APK. The Linux
`lib/main.dart`, process protocol and reviewed `pubspec.lock` stay unchanged.

The host package is `org.urgal.player.preview.native2`. Future packaging must
use the exact verified official Flutter 3.50.4 stable SDK/Dart 3.14.4 and the
existing actual lock. Generate the stock Android scaffold with that SDK in a
fresh stage (`flutter create --no-pub --platforms=android --org
org.urgal.player.preview --project-name native2 <stage>`), overlay this
`app/src/main/kotlin/` tree into its `android/app/src/main/kotlin/`, copy the
tracked Dart source and lock, then build with `--target lib/android_generated.dart`.
The package/namespace/MainActivity must match the JNI symbols. Do not create
an independent Gradle template or silently change the package versions. The
actual pinned Android template, Gradle/JDK/SDK/NDK and ARM64 native artifact
must be verified in the hosted packaging task before an APK is accepted.

The native companion is the separate `urgal-android-adapter` Rust cdylib;
install its actual locked ARM64 `liburgal_android_adapter.so` into the generated
Android app's `src/main/jniLibs/arm64-v8a/`. The native owner must be built with
the exact Android target/NDK and pass the real Vulkan/device, 16-KiB alignment,
APK and lifecycle acceptance gates. No Android permissions, real game paths,
SAF access, commercial assets, CPU screenshots, media or per-frame Dart IPC
are introduced by this overlay.

## Owner and protocol

The pinned official Flutter engine `TextureRegistry.SurfaceProducer` API
provides a Java `Surface` for a `Texture(textureId)` widget; this is not a
PlatformView and no raw handle or frame buffer crosses Dart. The main thread
owns method results, Flutter producer creation/size/callback/release and the
`nativeInvalidate` scalar admission barrier. One session-specific owner
`HandlerThread` owns all other JNI calls. Each draw obtains a fresh Java
`Surface`; Kotlin never calls `Surface.release`. The Rust side owns the actual
ANativeWindow reference, render device, current epoch, submission and drain.

The generated method channel `org.urgal/native2-generated` accepts only:

- `start {engine,width,height}`: explicit immutable `demo`, `ethornell`, or `entis`,
  positive physical pixels up to 4096. Demo uses 16:9 (minimum 128x72),
  Ethornell and Entis the authored 4:3 (minimum 128x96). Returns exactly
  `sessionId` and `textureId` only after the qualifying actual native draw/present (0 for Demo/Ethornell, 9 for Entis stage 0).
  The direct engine requires the locked native `ethornell-generated` feature
  and sixth JNI method `nativeStartEthornell`. The official combined-generated profile enables the seventh JNI method `nativeStartEntis`.
- `confirm {sessionId}`: one discrete tap or Return edge, only ready and focused;
  returns `true` only after actual same-epoch present. A stale/busy/error
  request does not replay; bounded transient retry may retain an edge only
  within the exact valid epoch and native retry promises no consumption.
  The direct Ethornell choice admits only one generated input; native status
  8 proves its actual upstream store and presentation before returning success. Entis accepts two authored advances; native status 10/11 proves the corresponding actual VM stage/presentation, not a save. Host refuses a third edge.
- `resize {sessionId,width,height}`: retires any old target before changing
  producer extent, then requests a fresh higher-epoch present; zero suspends
  and returns only after retirement. No old draw is admitted after invalidation.
- `pause` / `resume {sessionId}`: actual target retire / actual present. Host
  Activity pause/focus and producer cleanup invalidate immediately even if
  Dart is stopped or its control message has not arrived.
- `close {sessionId}`: returns `true` only after native retirement and close
  both succeed and producer release has been performed. Detach follows the
  same admission and owner drain sequence; no early release to manufacture ack.

Native status 0 means actual operation proof; 1 is stale, not a new ack; 2 is
bounded transient retry; 3 requires replacement. Negative statuses fail the
session. Native invalidate is a bounded 40-ms main-thread admission barrier,
not GPU retirement. A timeout poisons the process/session; the owner still
attempts actual retirement and close when possible. Only native retire 0 is
accepted as clean drain/drop (or proven absence for that exact admitted epoch),
and only close 0 authorizes a clean owner close. Direct-only statuses 4/5/6/7/8
are distinct: 4 is an actual intermediate present, not READY or store success;
one bounded same-epoch follow-up after 16 ms sends confirm=false. Status 5
proves drain/drop with poisoned play; do not replace/resume, close the owner.
Status 6/7 proves owner dropped with poisoned/unverified close, allowing producer
release and thread shutdown, never a clean success. Status 8 is accepted only
for the one pending Ethornell input. Entis statuses 9/10/11 are actual presented stage 0/1/2. A no-input draw must retain the exact prior stage; a confirm must advance by one. Direct input interruption fails/retire-closes
rather than replaying across surface epochs. Global positive
session IDs never reuse; epochs monotonically increase per session. No new
session after unconfirmed teardown or sticky native quarantine.

For the generated acceptance harness, `UrgalGenerated` log tag emits bounded
actual operation receipts: `PRESENTED session=N epoch=M confirm=0|1 width=W height=H`,
first `READY session=N epoch=M texture=T`, `INVALIDATED session=N epoch=M`
(admission only), `RETIRED session=N epoch=M` (actual drain/drop), and
`CLOSED session=N clean=0|1` (clean=1 iff no previous poison/release failure).
Direct only: `STORED session=N epoch=M` follows actual status 8 in the current
epoch. Intermediate direct status 4 logs only actual PRESENTED confirm=0;
neither READY nor STORED is inferred. Entis logs `ENTIS_STAGE session=N epoch=M stage=0|1|2 revision=1|2|3` immediately after the paired actual PRESENTED receipt; it never logs STORED.
These are emitted only after exact JNI success and current generation checks,
not from texture allocation; generated pixel/physical-device witnesses remain
independently required.

`android_host/test/generated_reconcile_test.dart` is a separate generated
Android source test; copy it into the Android build stage's tests explicitly,
not the existing Linux test set. It covers a layout/lifecycle change while busy,
then canceled receipt, one bounded non-input retry and no confirm replay.
It also covers the generated engine selector, compact authored aspect ratios,
and the one-shot Ethornell input, two-step Entis input and immutable choice with explicitly mocked method
channel receipts. The actual Vulkan, upstream store, native lifecycle and
Android product still require the independent hosted emulator/device gates.

The first generated fixture is on demand: initial attach, a valid size/surface
change, resume and one accepted input edge. It does not implement continuous
animation or a Flutter frame timer. The desktop artifact and Android handset
acceptance remain separate.

## Acceptance status

Source-only optional direct engine slice. Exact seven JNI names and statuses
were coordinated with the native adapter. The Flutter SurfaceProducer methods
were checked against the pinned SDK's official Java source. The local standalone
Dart 3.14.4 formatter parses the changed Dart sources, but the cloud lacks the
complete Flutter/Android SDK, Gradle/Kotlin compiler and Android device at this
checkpoint; **no Flutter test/compile, Kotlin compile, APK, emulator or native
display claim** is made. Require
real hosted locked build plus actual device lifecycle (start/present, input,
resize, pause/cleanup/resume, close, stale generation refusal and no overlap)
before merging as a qualified Android product.
