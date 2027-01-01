# Targeting, frequency & schedule

All three blocks are **optional**. Without `targeting` or a schedule there is no
limit of that kind. An empty list or `null` means the same. Without `frequency`,
a message that the user dismissed never shows again.

## Targeting

- `minAppVersion` / `maxAppVersion` are numbers with dots (`1.13.0`), both
  included. Everything from the first `-` or `+` is ignored, so `2.0.0-beta`
  counts as `2.0.0`. A part that is not a number counts as 0, so `v1.2` is read
  as `0.2`.
- Available filters: `platforms`, `envs`, `minAppVersion`, `maxAppVersion`,
  `organizations`, `excludeOrganizations`, `roles`, `allowUserIds`,
  `denyUserIds`, `rules`.

### Your own attributes

`rules` target anything your app knows about a user. Report it under names of
your own in `IamHostBindings.currentUser()`:

```dart
IamUserContext(
  // userId, platform, env, appVersion…
  attributes: {
    'plan': user.plan,            // 'gold'
    'points': user.points,        // 250
    'has_ordered': user.orders.isNotEmpty,
    'interests': user.interests,  // ['food', 'travel']
  },
)
```

Then use those names in a message:

```json
"targeting": {
  "rules": [
    { "attribute": "plan",   "op": "any_of",   "values": ["gold", "silver"] },
    { "attribute": "points", "op": "at_least", "values": ["100"] }
  ]
}
```

| `op`         | Fits when the attribute                                         |
|--------------|-----------------------------------------------------------------|
| `any_of`     | is one of `values`. The default.                                |
| `none_of`    | is none of `values`, or is missing.                             |
| `at_least`   | is a number equal to or above the one in `values`.              |
| `at_most`    | is a number equal to or below the one in `values`.              |
| `is_set`     | has a value. `values` is not used.                              |
| `is_not_set` | is missing, `null`, or an empty text or list. `values` is not used. |

- Every rule must fit, together with the other filters.
- `values` is always a list of texts, also for numbers and for `"true"` and
  `"false"`. Numbers compare by value: `"250"` fits `250` and `250.0`.
- Texts must be equal, including capital letters.
- When your app reports a list, one fitting item is enough for `any_of`,
  `at_least` and `at_most`, and one listed item is enough to fail `none_of`.
- `any_of`, `at_least` and `at_most` never fit a missing attribute.
- **Package version 0.2.0 and older ignore `rules`** and show the message to
  everybody who passes the other filters. Set `minAppVersion` to the first
  version of your app with a newer package.
- A later package version may add values for `op`. This version skips a message
  with an `op` it does not know.

## Frequency

The package counts per device, not per user. People who share a phone share its
counts, dismissals, taps and variants. They are
[saved on the device](api.md#where-the-state-is-saved).
`IamService.resetState()` clears them for everybody on that phone, for example on
logout.

- `maxImpressions` caps the number of times a message is shown.
- `dismissBehavior` decides what happens after the user dismisses the message
  with the ×, a tap outside, a swipe or the back gesture. It is not a dismiss
  when your app closes the message, for example by replacing the page under it.
  - `do_not_show_again` — the message does not show again. The default.
  - `allow_retry` — the message is eligible again on the next trigger.
- A tap on a CTA stops the message for good, whatever `dismissBehavior` says. This
  goes for every button, also one with the action `close` or with a link that
  cannot be opened. To let people see a message again later, use `allow_retry`
  and let them close it with the ×.

## Schedule

- `startAt` / `endAt` are ISO-8601 timestamps. End them with `Z` for UTC or with
  an offset such as `+07:00`. Without either, every phone reads them in its own
  time zone.
- A day that does not exist rolls over: `2026-02-30` is read as 2 March.
- Both are optional and independent — set only the bound you need.

## Variants

- The user id and the message id decide the first choice. The device then keeps
  that variant by its place in the list, also when you change the weights, even
  to 0. Set `enabled` to `false` to stop a message.
- Add new variants at the end. When you insert or reorder them, people get what
  is at their place now. To start a new test, use a new message `id`.
- Without a `userId` everybody gets the same variant. The choice is only kept once
  there is a user id. To test before login, use an id of the installation.

## CTA actions

| Action         | Behavior                                                          |
|----------------|-------------------------------------------------------------------|
| `close`        | Closes the message. It does not show again: see above.            |
| `deep_link`    | Calls `IamHostBindings.openDeepLink(url)` (in-app route).         |
| `external_url` | Calls `IamHostBindings.openExternalUrl(url)` (system browser).    |

A failed `deep_link` or `external_url` emits an `iam_cta_invalid_path` analytics
event. So does an address that starts with `javascript:`, `data:`, `vbscript:`
or `file:`: the package never hands it to the host.

See the [JSON schema full example](json-schema.md#full-example) for the
exact field layout under `targeting`, `frequency`, `startAt` / `endAt`
and CTA blocks.
