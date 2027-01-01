# remote_in_app_messaging

> Host-agnostic, JSON-driven **in-app messaging** for Flutter.
> Drive **modal**, **bottom sheet**, **fullscreen** and **image-only** messages
> from a remote payload (e.g. Firebase Remote Config) — with targeting, A/B
> variants, frequency caps and full visual styling from JSON.
>
> The host supplies remote configuration, analytics, and navigation.

[![pub package](https://img.shields.io/pub/v/remote_in_app_messaging.svg)](https://pub.dev/packages/remote_in_app_messaging)

---

## TL;DR

1. Host loads a JSON payload (from Remote Config, a CDN, a file, …).
2. Package parses it, decides **what to show / when / to whom**.
3. Package renders a **modal / bottom sheet / fullscreen / image-only** message.
4. Host handles side-effects (analytics, deep links, URLs, logs) via a single
   `IamHostBindings` contract.

## Why this package

- **Host-agnostic.** Zero dependency on Firebase, analytics, or navigation
  libraries in `lib/`. Plug in whatever you already have.
- **JSON-driven end-to-end.** Content **and** visuals (colors, paddings,
  text styles, CTA shapes, …) can be changed remotely without shipping a
  new build.
- **Tolerant parser.** Unknown fields are ignored; malformed entries are
  skipped and logged via `IamHostBindings.logError`.
- **Backward compatible by design.** Adding a field is always optional with
  a safe default, so existing JSON keeps working across versions.
  Widget-level args always win over JSON.

## Features

| Category          | Supported                                                                  |
|-------------------|----------------------------------------------------------------------------|
| Layouts           | `modal`, `bottom_sheet`, `fullscreen`, `image_only_modal`                  |
| Triggers          | `on_launch`, `on_route`, `on_event` (with param matching + optional delay) |
| Targeting         | Platform · env · app-version range · orgs · roles · allow / deny user ids · your own attributes |
| A/B               | Weighted random variants, **sticky per device + message**                  |
| Frequency         | `maxImpressions` + `dismissBehavior` (`do_not_show_again` / `allow_retry`) |
| Saved on device   | Views, dismissals, taps and variants, without setup                        |
| Schedule          | `startAt` / `endAt` (ISO-8601 with `Z` or an offset)                       |
| CTA actions       | `close`, `deep_link`, `external_url`                                       |
| Styling           | Full `IamBody` + `IamCtaButton` styling from JSON                          |
| Kill switch       | `IamHostBindings.isEnabled`                                                |

## Install

```yaml
dependencies:
  remote_in_app_messaging: ^0.4.0
```

Requirements: **Flutter ≥ 3.47**, **Dart ≥ 3.13**.
Development and verification use **FVM Flutter 3.50.0**.

### Local integration

For local development, use a path override in a host app:

```yaml
dependency_overrides:
  remote_in_app_messaging:
    path: ../remote_in_app_messaging/packages/remote_in_app_messaging
```

Run `fvm flutter pub get` in the host after adding the override. See
[local SDK integration](doc/local-integration.md) for theme, localization,
and public UI type compatibility details.

### Git dependency

The package lives in a subfolder of its repository, so a git dependency needs
`path`:

```yaml
dependencies:
  remote_in_app_messaging:
    git:
      url: https://github.com/dwikyhardi/remote_in_app_messaging.git
      path: packages/remote_in_app_messaging
```

## Quick taste

A minimal setup looks like this — see the [Quick start](doc/quick-start.md)
for the full walkthrough.

```dart
IamService.init(MyIamHostBindings(remoteConfig, analytics, navKey));

// Run the engine on app start, route changes and analytics events:
IamService.instance?.onAppLaunch();
IamService.instance?.onRoute('/home');
IamService.instance?.onEvent('card_activated', {'status': 'success'});
```

And the smallest useful payload:

```json
{
  "version": 1,
  "messages": [
    {
      "id": "promo_new_card_2025",
      "layout": "modal",
      "trigger": { "type": "on_launch" },
      "variants": [
        {
          "weight": 100,
          "content": {
            "title": "Your new card is ready",
            "body":  "Activate it now to start spending.",
            "primaryCta":   { "label": "Activate", "action": "deep_link", "url": "/card" },
            "secondaryCta": { "label": "Later",    "action": "close" }
          }
        }
      ]
    }
  ]
}
```

### What is saved

The package saves on the device how often each message was shown, whether it was
closed or its button was tapped, and its variant. This works without setup and
survives a restart:

- A message that someone closed does not come back, unless its `dismissBehavior`
  is `allow_retry`.
- A message whose button someone tapped does not come back at all. This goes for
  every button, also one with the action `close`.
- `IamService.instance?.resetState()` forgets all of it, for example on logout.

To save it elsewhere, pass a `store` to `IamService.init`. In widget tests, pass
`store: InMemoryIamStateStore()`, because a test does not wait for files. See
[Public API](doc/api.md#where-the-state-is-saved).

## Documentation

Full reference docs live under [`doc/`](doc):

- [Quick start (5 minutes)](doc/quick-start.md) — implement
  `IamHostBindings`, initialize `IamService`, wire triggers.
- [Triggers](doc/triggers.md) — `onAppLaunch` / `onRoute` / `onEvent` and
  where to call them from.
- [JSON schema](doc/json-schema.md) — full payload, layouts
  (including `image_only_modal`), enums, optional fields.
- [Targeting, frequency & schedule](doc/targeting-and-frequency.md) —
  audience filters, rate limits, time windows, and CTA actions.
- [Styling via JSON](doc/styling.md) — `IamBodyStyle` /
  `IamCtaButtonStyle` fields, JSON style primitives, enum values,
  precedence rules.
- [Public API](doc/api.md) — `IamService` surface and where to find the
  `IamHostBindings` contract.
- [Automated releases](doc/releasing.md) — CI, release tags, and pub.dev setup.

## Demo

A 1-minute walkthrough of the package in action:

[![Watch the demo on YouTube](https://img.youtube.com/vi/WpuLo9xHrmo/hqdefault.jpg)](https://youtube.com/shorts/WpuLo9xHrmo)

> ▶︎ <https://youtube.com/shorts/WpuLo9xHrmo>

## Example app

The [example app](example/README.md) shows every layout, the triggers, targeting
and frequency.

## License

This project is licensed under the MIT License — see the [`LICENSE`](./LICENSE) file for details.
