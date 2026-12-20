# Targeting, frequency & schedule

All three blocks are **optional**. When omitted (or set to an empty list /
`null`) the message has no constraint on that dimension.

## Targeting

- All fields are optional. Empty list / `null` means "no constraint".
- `minAppVersion` / `maxAppVersion` are numbers with dots (`1.13.0`), both
  included. Everything from the first `-` or `+` is ignored, so `2.0.0-beta`
  counts as `2.0.0`. A part that is not a number counts as 0, so `v1.2` is read
  as `0.2`.
- Available filters: `platforms`, `envs`, `minAppVersion`, `maxAppVersion`,
  `organizations`, `excludeOrganizations`, `roles`, `allowUserIds`,
  `denyUserIds`.

## Frequency

- `maxImpressions` caps the number of times a message is shown per user.
- `dismissBehavior` decides what happens after the user dismisses the message
  with the ×, a tap outside, a swipe or the back gesture. A tap on a CTA is not
  a dismiss, not even with the action `close`, so the message can return after
  it. Use `maxImpressions` to limit that.
  - `do_not_show_again` — the message is locked out for the user.
  - `allow_retry` — the message is eligible again on the next trigger.

## Schedule

- `startAt` / `endAt` are ISO-8601 timestamps. End them with `Z` for UTC or with
  an offset such as `+07:00`. Without either, every phone reads them in its own
  time zone.
- Both are optional and independent — set only the bound you need.

## CTA actions

| Action         | Behavior                                                          |
|----------------|-------------------------------------------------------------------|
| `close`        | Closes the message. Does not count as a dismiss: see above.       |
| `deep_link`    | Calls `IamHostBindings.openDeepLink(url)` (in-app route).         |
| `external_url` | Calls `IamHostBindings.openExternalUrl(url)` (system browser).    |

A failed `deep_link` or `external_url` emits an `iam_cta_invalid_path` analytics
event.

See the [JSON schema full example](json-schema.md#full-example) for the
exact field layout under `targeting`, `frequency`, `startAt` / `endAt`
and CTA blocks.
