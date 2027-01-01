# Message fields

Every field of the JSON the `remote_in_app_messaging` package reads, and what it
really does. This page follows the package in this repository. Apps with version
0.2.0 or older of the package behave differently in a few places: see the
[list at the end](#apps-with-package-version-020-or-older).

The dashboard writes these fields for you. You need this page when you write
JSON by hand, import a file, or wonder why a message behaves the way it does.

## The document

```json
{
  "version": 1,
  "messages": []
}
```

| Field | Type | What it does |
|---|---|---|
| `messages` | list of messages | Order matters: the first message that fits is shown, and only that one |
| `version` | anything | The package ignores it |

A file that is only a list of messages, without `{"messages": ...}` around it,
works too.

## Rules for every field

- **Unknown fields are ignored.** The dashboard keeps them when you edit a
  message.
- **`null` is the same as leaving the field out.** The only exception is `id`.
- **One mistake skips the whole message.** A wrong type, an unknown choice or a
  date that cannot be read makes the app skip the message and log an error. The
  other messages still load. The dashboard does not publish such a message.
- **Whole numbers are cut, not rounded.** `weight`, `maxImpressions` and
  `delayMs` accept `0.9` and use `0`. A number too large to store, such as
  `1e999`, skips the message.
- **Colors** are `#RRGGBB` or `#AARRGGBB`, where `AA` is how solid the color is.
  The `#` is optional. Any other text, such as `red` or `#FFF`, is ignored
  without an error.
- **Names are exact.** `showclosebutton` is an unknown field, and `iOS` is not
  `ios`.

## Message

| Field | Type | Default | What it does |
|---|---|---|---|
| `id` | text, required | | Name of the message. Phones remember under this name how often it was shown and whether it was closed or a button was tapped. A new id starts again from zero for everybody |
| `enabled` | true or false | `true` | `false` hides the message from everybody |
| `layout` | `modal`, `bottom_sheet`, `fullscreen`, `image_only_modal` | `modal` | How it looks. See [Layouts](#layouts) |
| `showCloseButton` | true or false | `true` | The × button, for all variants. See [Closing a message](#closing-a-message) |
| `startAt` | date | no start | Shows from this moment on |
| `endAt` | date | no end | Shows up to and including this moment |
| `trigger` | object | app opened | When to show it |
| `targeting` | object | everybody | Who sees it |
| `frequency` | object | see below | How often one person sees it |
| `variants` | list | empty | What it says. Without variants the message never shows |

### Dates

Write dates like `2026-01-31T09:00:00Z`.

- End with `Z` for UTC, or with an offset such as `+07:00`. Without either, every
  phone reads the date in its own time zone.
- `2026-01-31` alone means the very start of that day, also for `endAt`.
- A day that does not exist rolls over: `2026-02-30` is read as 2 March.
- The clock of the phone decides. The package does not ask a server for the time.

## `trigger`

| Field | Type | Default | What it does |
|---|---|---|---|
| `type` | `on_launch`, `on_route`, `on_event` | `on_launch` | What the message waits for |
| `routePath` | text | none | For `on_route`: the path of the screen, exactly as the app reports it. There are no wildcards. Without it the message never shows |
| `eventName` | text | none | For `on_event`: the exact name of the event. Without it the message never shows |
| `eventParamsMatch` | object | `{}` | For `on_event`: every detail named here must be equal in the event. Extra details of the event do not matter |
| `delayMs` | whole number | `0` | Milliseconds to wait before showing. Below 0 counts as 0 |

- The app decides when to report "opened", a screen or an event. The package only
  reacts to what the app reports.
- `eventParamsMatch` compares values, not text: `3` is not `"3"`, but `3` and
  `3.0` are equal.
- A required `null` matches an event where that detail is `null` or missing.
- A list or object inside `eventParamsMatch` must have the same content. Apps with
  package version 0.3.0 or older never match one, so the message never shows
  there.
- While a message waits for its `delayMs`, the package ignores every other
  trigger, as if the message were already on screen.
- `routePath`, `eventName` and `eventParamsMatch` do nothing for another `type`.

## `targeting`

All rules must fit. An empty list or a missing field means no limit.

| Field | Type | What it does |
|---|---|---|
| `platforms` | list of texts | The package documents `android` and `ios`. It compares with whatever the app reports |
| `envs` | list of texts | Environment names the app reports, such as `production` |
| `minAppVersion` | text | Oldest app version, included |
| `maxAppVersion` | text | Newest app version, included |
| `organizations` | list of texts | Only people in one of these. People without an organization do not see it |
| `excludeOrganizations` | list of texts | Not for people in one of these. People without an organization do see it |
| `roles` | list of texts | Only people with at least one of these roles |
| `allowUserIds` | list of texts | Only these users. The other rules still count too |
| `denyUserIds` | list of texts | Never these users, even when `allowUserIds` names them |
| `rules` | list of [rules](#your-own-rules) | Anything else the app reports about a person |

Versions are numbers with dots, such as `1.13.0`:

- Missing parts count as 0: `2` is the same as `2.0.0`.
- Everything from the first `-` or `+` is ignored: `2.0.0-beta` is read as
  `2.0.0`.
- A part that is not a number counts as 0: `v1.2` is read as `0.2`.
- An empty text means no limit.

### Your own rules

For everything the fields above do not cover, such as a plan, a city or a number
of points. The app decides what it reports, and under which names: see
[Your own attributes](../../../packages/remote_in_app_messaging/doc/targeting-and-frequency.md#your-own-attributes).

```json
"rules": [
  {"attribute": "plan", "op": "any_of", "values": ["gold", "silver"]},
  {"attribute": "points", "op": "at_least", "values": ["100"]}
]
```

| Field | Type | Default | What it does |
|---|---|---|---|
| `attribute` | text | empty | The name the app reports |
| `op` | see below | `any_of` | How to compare |
| `values` | list of texts | empty | What to compare with. Numbers are written as text too |

| `op` | The person sees the message when the attribute |
|---|---|
| `any_of` | is one of the values. Without values: nobody |
| `none_of` | is none of the values, or is not reported |
| `at_least` | is this number or higher |
| `at_most` | is this number or lower |
| `is_set` | has any value |
| `is_not_set` | is not reported, or is empty |

- All rules must fit. For "one or the other", make two messages.
- Names and texts must be exactly equal, including capital letters. Numbers are
  compared by value: `"3"` fits `3` and `3.0`.
- True or false is written as `"true"` or `"false"`.
- When the app reports a list, one fitting item is enough. For `none_of`, one
  listed item is enough to hide the message.
- `at_least` and `at_most` use only the first value. When it is not a number, the
  message never shows.

## `frequency`

| Field | Type | Default | What it does |
|---|---|---|---|
| `maxImpressions` | whole number | no limit | How often one person may see it. 0 or less means never |
| `dismissBehavior` | `do_not_show_again`, `allow_retry` | `do_not_show_again` | What happens after the person closes it |

- **Tapping a button stops the message for good**, also with `allow_retry` and also
  a button with the action `close`. Apps with package version 0.4.0 or older show
  it again after a tap, until `maxImpressions` is reached. Set `maxImpressions` on
  every message with a button while people still use such an app.
- Closing means the × button, a tap next to the message, a swipe down on a bottom
  sheet, or the back gesture.
- Counting happens on the phone, and lasts when the app restarts. In apps with
  package version 0.4.0 or older it only lasts when the app gives the package a
  lasting store such as `HiveIamStateStore`.

## `variants`

| Field | Type | Default | What it does |
|---|---|---|---|
| `weight` | whole number | `1` | Share compared with the other variants. 70 and 30 give 70% and 30%. 0 or less is never picked |
| `content` | object | empty | What this variant shows |

- The choice depends on the user id and the message id. The same person gets the
  same variant on every phone, as long as the weights stay the same. Apps with
  package version 0.3 or older choose in another way than newer ones.
- After the first time, the phone remembers the variant by its place in the list.
  It does not when the app gives no user id: then everybody gets the same variant.
  Later changes of weight do not move that person. When you reorder or remove
  variants, they get whatever is at that place now, or a new pick when that place
  is gone. To test something new, use a new message id.
- When every weight is 0 or less, the message never shows.

## `content`

| Field | Type | Default | What it does |
|---|---|---|---|
| `title` | text | empty | Heading. Also sent to analytics as `variant_title` |
| `body` | text | empty | Text below the heading |
| `imageUrl` | text | none | Image above the heading. See below |
| `primaryCta` | button | none | Main button, filled |
| `secondaryCta` | button | none | Second button, plain text |
| `backgroundColor` | color | theme | Background of the **main button only**. For the message itself use `style.backgroundColor` |
| `textColor` | color | theme | Text of the **buttons only**. For the other texts use `style.titleStyle` and `style.bodyStyle` |
| `style` | object | none | How it looks. See [`content.style`](#contentstyle) |

Images:

- An address that starts with `http://` or `https://` is loaded from the
  internet. Everything else is the name of an image inside the app.
- An address that starts with `javascript:`, `data:`, `vbscript:` or `file:` is
  an error, and apps leave such an image out.
- PNG, JPEG, WebP, GIF, BMP and SVG work. `.webm` is a video and does not.
- SVG is recognized by `.svg` at the end of the file name. Apps with package
  version 0.3.0 or older do not recognize `logo.svg?v=2`.

## Buttons (`primaryCta`, `secondaryCta`)

| Field | Type | Default | What it does |
|---|---|---|---|
| `label` | text | empty | Text on the button |
| `action` | `close`, `deep_link`, `external_url` | `close` | What a tap does, after the message has closed |
| `url` | text | none | For `deep_link` a place in the app, for `external_url` a web address |
| `style` | object | none | How it looks. See [Button style](#button-style) |

- Every tap closes the message, whatever the action is.
- `url` without an `action` does nothing, because the default action is `close`.
- `deep_link` or `external_url` without `url` opens nothing. The app only reports
  `iam_cta_invalid_path` to analytics.
- The app opens the address, so it decides which addresses work.
- For `external_url`, an address that does not start with `http://` or
  `https://` is an error. For `deep_link`, one that starts with `javascript:`,
  `data:`, `vbscript:` or `file:` is an error, and apps never open it. Your
  app's own addresses, such as `myapp://sale`, work.

## Layouts

| | `modal` | `bottom_sheet` | `fullscreen` | `image_only_modal` |
|---|---|---|---|---|
| Shows | Card in the middle | Panel from below | Whole screen | Only the image |
| A tap next to it closes it | yes | yes | no | yes |
| Content alignment | always centered | `style.crossAxisAlignment` | `style.crossAxisAlignment` | not used |
| Scrolls long content | with `style.scrollable` | with `style.scrollable` | yes | no |
| Default image fit | `cover` | `cover` | `cover` | `contain` |

`image_only_modal` uses only `imageUrl`, `primaryCta`, `style.imageFit`,
`style.imageHeight`, `style.imageWidth`, `style.showCloseButton` and the
message's `showCloseButton`:

- A tap on the image is a tap on `primaryCta`, even when that button has
  `enabled: false`. Its `label` is not shown, but goes to analytics.
- The image is never higher than 70% of the screen.
- When the image cannot be loaded, the message closes itself. It counts as shown,
  also for `maxImpressions`, but not as closed by that person. The other layouts
  show the rest of the message without the image.
- People who get a variant without `imageUrl` do not see the message. It does not
  count as shown, and the next message that fits gets its turn.

### Closing a message

On `fullscreen` the × button and the buttons are the only ways out, apart from
the back gesture of Android. Without the × and without a button that can be
tapped, people on an iPhone are stuck.

## `content.style`

Everything is optional. Sizes are in logical pixels and must be 0 or more: Flutter
fails to draw many negative ones.

| Field | Type | Default | What it does |
|---|---|---|---|
| `padding` | [spacing](#spacing) | 20 on all sides | Space around the content |
| `imageBottomSpacing` | number | `16` | Space below the image |
| `titleBottomSpacing` | number | `8` | Space below the title |
| `bodyBottomSpacing` | number | `16` | Space below the text |
| `primaryCtaBottomSpacing` | number | `8` | Space below the main button, also when there is no second one |
| `crossAxisAlignment` | `start`, `end`, `center`, `stretch`, `baseline` | `stretch` | Horizontal place of the content. Ignored on `modal`. `baseline` looks like `start` |
| `textAlign` | `left`, `right`, `center`, `justify`, `start`, `end` | `center` | Alignment of title and text |
| `scrollable` | true or false | `true` on `fullscreen`, else `false` | Lets long content scroll |
| `backgroundColor` | color | none | Background of the message |
| `titleStyle` | [text style](#text-style) | large title of the app's theme | Replaces the theme's style whole. Set `fontSize` too, or the title becomes small |
| `bodyStyle` | [text style](#text-style) | body text of the app's theme | Replaces the theme's style whole |
| `imageFit` | `fill`, `contain`, `cover`, `fit_width`, `fit_height`, `none`, `scale_down` | `cover`, or `contain` on `image_only_modal` | How the image fills its space |
| `imageHeight` | number | height of the image | Fixed height |
| `imageWidth` | number | width of the image | Only for `image_only_modal` |
| `imageBorderRadius` | [corners](#corners) | square | Not for `image_only_modal`, which always has corners of 16 |
| `showCloseButton` | true or false | `true` | `false` hides the × for this variant. The message's own `showCloseButton: false` hides it for every variant, whatever this says |
| `closeIconColor` | color | theme, or white on an image | Color of the × |
| `closeButtonBackgroundColor` | color | none, or see-through black on an image | Circle behind the × |
| `closeButtonAlignment` | [place](#place-of-the-close-button) | `top_right` | Corner of the × |
| `closeButtonTooltip` | text | "Close" in the language of the app | Read out by screen readers |
| `primaryCtaStyle` | [button style](#button-style) | none | Used only when `primaryCta.style` is missing. The two are never mixed |
| `secondaryCtaStyle` | [button style](#button-style) | none | The same for `secondaryCta` |
| `ctaMinimumSize` | [size](#size) | height 44, full width | Smallest size of both buttons. Wins over a button's own `minimumSize` |
| `ctaBorderRadius` | [corners](#corners) | theme | Corners of both buttons. Wins over a button's own `borderRadius` |

## Button style

For `primaryCta.style`, `secondaryCta.style`, `style.primaryCtaStyle` and
`style.secondaryCtaStyle`.

| Field | Type | Default | What it does |
|---|---|---|---|
| `backgroundColor` | color | `content.backgroundColor` | Main button only |
| `foregroundColor` | color | `content.textColor` | Text color. `textStyle.color` wins over it |
| `overlayColor` | color | theme | Color of the ripple on a tap |
| `textStyle` | [text style](#text-style) | theme | Text of the button |
| `padding` | [spacing](#spacing) | theme | Space inside the button |
| `minimumSize` | [size](#size) | height 44, full width | Used only without `style.ctaMinimumSize` |
| `borderRadius` | [corners](#corners) | theme, or 8 when only `border` is set | Used only without `style.ctaBorderRadius` |
| `border` | `color`: color, `width`: number | none | Line around the button. The color defaults to black, the width to 1 |
| `elevation` | number | theme | Shadow. Main button only |
| `iconAlignment` | `start`, `end` | `start` | **No visible effect.** JSON cannot give a button an icon |
| `enabled` | true or false | `true` | `false` shows a gray button that cannot be tapped |

## Shared shapes

### Spacing

Use one of these three. The first one that is set wins, and the rest is ignored.

1. `all`, as in `{"all": 16}`
2. `horizontal` and `vertical`, as in `{"horizontal": 16, "vertical": 8}`
3. `left`, `top`, `right` and `bottom`, as in `{"left": 8, "top": 4}`

A side that is left out is 0, not the default.

### Corners

Either `{"all": 8}`, or any of `topLeft`, `topRight`, `bottomLeft` and
`bottomRight`. `all` wins. A corner that is left out is 0.

### Size

`{"width": 200, "height": 48}`. Without `width` the button is as wide as
possible. Without `height` the smallest height is 44. In apps with package version
0.3.0 or older it is 0.

### Place of the close button

Either `{"named": "top_right"}` or `{"x": 1, "y": -1}`. `named` wins.

Names: `top_left`, `top_center`, `top_right`, `center_left`, `center`,
`center_right`, `bottom_left`, `bottom_center`, `bottom_right`.

The × always sits in a corner. Only these four names are exact: `top_left`,
`top_right`, `bottom_left` and `bottom_right`. `center_left` gives top left,
`top_center`, `center` and `center_right` give top right, and `bottom_center`
gives bottom right. For `x` and `y` only the sign counts: an `x` below 0 is left,
a `y` above 0 is bottom.

### Text style

| Field | Type | Note |
|---|---|---|
| `color` | color | |
| `fontSize` | number | |
| `fontWeight` | `w100` to `w900` in steps of 100, `normal` (400), `bold` (700) | A number such as `700` skips the message |
| `fontStyle` | `normal`, `italic` | |
| `letterSpacing` | number | May be below 0 |
| `wordSpacing` | number | May be below 0 |
| `height` | number | Line height as a multiple of the font size |
| `fontFamily` | text | A font inside the app |

## What the dashboard warns about

The dashboard marks a message with an **error** exactly when apps would skip it,
and refuses to publish it. Everything on this page that makes a message never
show, trap people or ignore a setting gives a **warning**. You can publish with
warnings.

## Apps with package version 0.2.0 or older

The preview and the checks follow the current package. Apps that still use an
older version differ here, until they update:

- **`targeting.rules` is ignored**, so everyone who fits the other fields sees the
  message. Set `minAppVersion` to the first version of your app with a newer
  package. The dashboard warns while that field is empty.
- `crossAxisAlignment: baseline` makes the message fail to draw, except on
  `modal`. The dashboard warns about it.
- `style.showCloseButton` and the `minimumSize` of a button have no effect.
- `style.backgroundColor` has square corners on `modal`, and leaves the strip with
  the handle of `bottom_sheet` and the edges of `fullscreen` in the color of the
  theme.
- `image_only_modal` without an image still shows nothing, but counts as shown and
  closed. With `do_not_show_again` that person never sees it, also after you add
  the image. The messages after it do not get their turn.
- An SVG image that cannot be loaded keeps spinning.
- Web apps compiled to JavaScript can pick another variant than phones do.
