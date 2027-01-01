## 0.5.0

- **Breaking:** dismissals, view counts and variants are now saved on the device
  when you pass no `store` to `IamService.init`. Before, they were lost when the
  app restarted, so a dismissed message came back.
  - Nothing changes for apps that pass a `store`. Keep passing it: the default
    uses another folder on phones and computers.
  - `maxImpressions` now counts across restarts for everyone else.
  - Widget tests that call `IamService.init` without a `store` must pass
    `store: InMemoryIamStateStore()`. A widget test does not wait for files, so no
    message would show.
  - When nothing can be saved, `logError` gets the error and messages show as
    before.
- **Breaking:** a message does not show again once someone tapped one of its
  buttons, also with `allow_retry` and also for a button with the action `close`.
  It used to come back after each tap until `maxImpressions`. Taps that an older
  version saved count too. To let a message come back, people close it with the ×
  and it has `allow_retry`.
- Add the dependency `path_provider`, which finds the folder to save in. It is not
  used on the web. `hive_ce_flutter` stays out.
- Add `path` to `HiveIamStateStore.open`, for a box outside the `Hive.init` folder.

## 0.4.0

- **Breaking:** the package no longer brings `hive_ce_flutter`. If your app calls
  `Hive.initFlutter()` or uses `path_provider`, add that package to your own
  `pubspec.yaml`.
- **Breaking:** removed public names and arguments that nothing in the package
  used:
  - `IamStateStore.delete`. Use `clear`, or `write` an empty `IamMessageState`.
  - `HiveIamStateStore.fromBindings`. Use
    `HiveIamStateStore(box, logError: bindings.logError)`.
  - `labelBuilder`, `isLoading` and `loadingIndicator` of `IamCtaButton`. Use a
    button of your own instead.
  - `isScrollControlled`, `isDismissible` and `showDragHandle` of
    `BottomSheetIamRenderer.show`, and `barrierDismissible` of
    `ImageOnlyModalIamRenderer`. All of them stay on.
  - the unnamed `IamRenderResult(...)`. Use `IamRenderResult.cta`, `.dismissed` or
    `.closedByApp`.
  - `IamAnalyticsMapper`, without a replacement, and `resolveStyleNullable`. Write
    `a ?? b ?? c` instead of `resolveStyleNullable(a, b, c)`.
  - the type names `IamBodyImageBuilder` and `IamBodyCloseButtonBuilder`. The
    arguments stay: write the function type instead.
  - the constructor arguments `repository`, `ctaDispatcher` and `analyticsMapper`
    of `InAppMessagingCoordinator`, `variantPicker` of `InAppMessagingEngine`,
    `parser` of `IamMessageRepository`, and `variant` of `EligibleMessage`. The
    package always uses its own objects now. You can still read
    `EligibleMessage.variant`.
- **Breaking:** people get another variant than before, also in a test that is
  running. A phone that already picked one for a message keeps it. Phones with an
  older version of the package can show the same person the other variant, so
  start new tests with a new message `id` once most people have this version.
  Before, two messages with the weights 1 and 1 went to exactly the same groups,
  or exactly the opposite ones, so one test changed the result of the other.

## 0.3.1

- Fix: two triggers at the same moment show one message. They used to show two on
  top of each other, or one message more often than `maxImpressions`.
- Fix: messages keep showing while `openDeepLink` or `openExternalUrl` is still
  running. A deep link that waited for its page to close used to hold back every
  message until then, or until a restart when a router replaced that page.
- Fix: a message that the app closes, for example by replacing the page under it,
  no longer counts as dismissed. There is no `iam_dismissed` event for it, and it
  can show again. A custom `IamRenderer` can report this with the new
  `IamRenderResult.closedByApp()`.
- Fix: a `modal` or `bottom_sheet` that is taller than the screen scrolls, so its
  buttons stay in reach. A short message with `scrollable: true` stays small, and
  a tall sheet stays below the status bar.
- Fix: `HiveIamStateStore.open()` gives a store that keeps working after the app
  calls `Hive.close()` or `Hive.deleteFromDisk()`, for example on logout. Before,
  no message showed until a restart. If your app opens the box itself, open it
  again or pass the new `reopen` to the constructor.
- Fix: `HiveIamStateStore.open()` accepts a box that is already open as
  `Box<Map>`.
- Fix: a message that waits for its `delayMs` no longer holds back other
  messages. It does not show if another message is on screen when the delay ends.
- Fix: a message also counts as closed when its navigator is removed. It used to
  block every later message.
- Fix: `invalidateCache()` during a load no longer keeps the old messages.
- Fix: `dispose()` and a second `init` stop a message that still waits or loads.
  It used to show anyway, sometimes on top of another one.
- Fix: after its `delayMs`, a message no longer shows when the user has left its
  route, when it does not fit the user who is logged in by then, or when the kill
  switch is off. A message also no longer shows when its page closed while the
  list was loading.
- Fix: `resetState()` also covers the message on screen. Closing it no longer
  locks it out again.
- Fix: `eventParamsMatch` compares lists and objects by their content.
- Fix: a message `id` over 255 bytes no longer makes the Hive box unreadable at
  the next start.
- Fix: an error in `trackEvent`, or while the tap is saved, no longer keeps the
  message or its link from opening. An `openDeepLink` or `openExternalUrl` that
  throws now sends `iam_cta_invalid_path`.
- Fix: an error in `isEnabled`, and a payload without a usable `messages` list,
  go to `logError`.
- Fix: a `loadMessagesJson` that throws before its first `await` is tried again.
- Fix: a message is not counted when its navigator goes away before it shows.
- Fix: a variant picked without a user id no longer stays after login.
- Fix: the `textStyle` of a button adds to the text style of the app's theme. It
  used to drop the theme's font and size.
- Fix: an SVG address with something after `.svg`, such as `logo.svg?v=2`, and an
  address that starts with `HTTPS://` load.
- Fix: a screen reader reads a tappable `image_only_modal` as a button with the
  `label` of `primaryCta`.
- Fix: the first line of a `modal` or `bottom_sheet` no longer runs under the ×.
- Fix: a `modal`, `bottom_sheet` or `fullscreen` with an image that cannot be
  loaded looks as if it had no image. Since 0.1.1 it showed a gray tile. An
  `imageErrorBuilder` of your own still replaces the image.
- Fix: an `image_only_modal` closes itself when its image cannot be loaded. It
  showed a gray tile that opened the link of `primaryCta`, and closing that tile
  could keep the message away for good. It still counts as shown, but not as
  dismissed.
- Add `errorBuilder` to `IamImage`.
- Fix: a short `modal` without a button is centered.
- Fix: a button size with only a `width` keeps the height of 44.
- Fix: a malformed color such as `12#3456` is ignored instead of read as another
  color.

## 0.3.0

- Security: a button never hands an address that starts with `javascript:`,
  `data:`, `vbscript:` or `file:` to `openDeepLink` or `openExternalUrl`. The tap
  counts as `iam_cta_invalid_path`. An image with such an address is left out,
  also for a custom `imageBuilder`, and an `image_only_modal` variant with one is
  skipped. Case, spaces and control characters in the address do not matter.
  The dashboard refuses to publish such addresses too.
- Add `targeting.rules`, which target anything the app reports about a user,
  such as a plan, a city or a number of points. Report it in the new
  `IamUserContext.attributes`. See `doc/targeting-and-frequency.md`. Older
  versions of the package ignore `rules`, so set `minAppVersion` too.
- Fix: an SVG that cannot be loaded shows the error tile instead of spinning
  forever. The `errorBuilder` of `buildIamImage` now works for SVG too.
- Fix: `crossAxisAlignment: baseline` no longer crashes the message. It is drawn
  like `start`.
- Fix: `style.backgroundColor` follows the rounded corners of the modal, and also
  colors the drag handle area of the bottom sheet and the safe areas of the
  full screen.
- Fix: `style.showCloseButton: false` hides the close button for that variant. It
  had no effect before. The message's own `showCloseButton: false` still hides it
  for every variant.
- Fix: `minimumSize` in the style of a button works when `style.ctaMinimumSize`
  is not set. It had no effect before.
- Fix: an `image_only_modal` variant without an image is skipped. It used to
  count as shown and dismissed, and kept the next message from showing.
- Fix: in web apps compiled to JavaScript, people get the same variant as on a
  phone. Phones and WebAssembly builds keep the variants they had.
- Docs: the styling, schema and targeting pages now describe what the code does.
- The repository is now a monorepo and the package lives in
  `packages/remote_in_app_messaging`. Installs from pub.dev are unaffected.
  Git dependencies must add `path: packages/remote_in_app_messaging`.
- Docs: the quick start shows how to load messages from the dashboard, directly
  or through Firebase Remote Config.

## 0.2.0 — 2026-11-18

- Add GitHub Actions CI and automatic tag/pub.dev release workflows, with
  FVM-pinned verification and OIDC publishing. See `doc/releasing.md` for setup.
- Migrate all renderers, shared UI widgets, public Material style parameters,
  example, and widget tests to `material_ui: ^1.11.1`, with
  `cupertino_ui: ^1.1.7` for adaptive UI. Modern `MaterialApp` themes and
  localizations work without `MaterialUiCompatibilityBridge`.
- Localize default close tooltips while preserving widget and JSON overrides.
- Fix CTA `ButtonStyle` merge order so explicit primary/secondary styles take
  precedence over JSON colors and built-in defaults, as documented.
- **Breaking:** require Flutter >=3.47 (Dart >=3.13) and extracted Material UI
  types for public widget styling arguments. Existing JSON and host bindings
  remain compatible. Pin development to FVM Flutter 3.50.0.

## 0.1.1
- `IamBody` now renders the image slot through `buildIamImage`, gaining native support for asset paths, `http(s)` URLs and `.svg` (raster + vector) — previously it only handled `Image.network`. Behavior for `imageUrl` pointing at a network raster image is unchanged; `imageBuilder` and `imageErrorBuilder` overrides are still honored.
- `buildIamImage` exposes an optional `errorBuilder` parameter (raster paths only); SVG rendering and existing call sites are unaffected.

## 0.1.0 — 2026-05-08

### Added
- `IamService` singleton with `init`, `onAppLaunch`, `onRoute`, `onEvent` and refresh hooks.
- `IamHostBindings` abstract host contract for remote payload, analytics, navigation, external URLs, logging and `isEnabled` kill switch.
- JSON schema `version: 1` with `messages[]`, `trigger`, `targeting`, `frequency`, `schedule` and weighted `variants[]`.
- Layouts: `modal`, `bottom_sheet`, `fullscreen`, `image_only_modal`.
- Triggers: `on_launch`, `on_route`, `on_event` (param matching, optional delay).
- Targeting: platform, env, app-version semver range, orgs, roles, allow/deny user ids.
- A/B variants: weighted random, sticky per user + message.
- Frequency: `maxImpressions` + `dismissBehavior` (`do_not_show_again` / `allow_retry`).
- Schedule windows: `startAt` / `endAt` (ISO-8601 UTC).
- CTA actions: `close`, `deep_link`, `external_url`.
- Tolerant JSON parser: unknown fields ignored, malformed entries skipped via `IamHostBindings.logError`.
- JSON styling for body and CTA via `IamBodyStyle` / `IamCtaButtonStyle`.
- JSON style primitives: `IamEdgeInsets`, `IamSize`, `IamBorderRadius`, `IamBorderSide`, `IamAlignment`, `IamTextStyle`.
- `parseIamColor` accepts `#rrggbb` and `#aarrggbb` (leading `#` optional).
- Style precedence: widget ctor arg > JSON `style` > built-in default.
- Eligibility + selection engine (`InAppMessagingEngine`).
- Trigger orchestration (`InAppMessagingCoordinator`).
- Per-message state persistence via `IamStateStore` + `HiveIamStateStore` (`hive_ce`).
- Semver range checks for app-version targeting.
- Modal, bottom sheet and fullscreen renderers on shared `IamRenderer` with `IamBody` and `IamCtaButton`.
- Runnable example under `example/` covering local JSON, simulated Remote Config refresh, all triggers, targeting/frequency edge cases and all layouts.
- `README.md` plus reference docs under `docs/` (quick start, triggers, schema, targeting, styling, API).
