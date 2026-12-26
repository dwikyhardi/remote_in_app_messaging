# Triggers

Each trigger runs the engine once: targeting, frequency, schedule and the
selected variant are all resolved before a renderer is shown.

A message with a `delayMs` is checked again when the delay ends. It does not show
when the user has left the route by then, when it does not fit the user who is
logged in by then, or when the kill switch is off. The package knows that a user
left a route when the page with that name is closed, or when your app reports
another route and that page is not on top. A message without a delay does not show
either when its page closed while the list was loading.

| Trigger     | Call                                         | Typical source                     |
|-------------|----------------------------------------------|------------------------------------|
| Launch      | `IamService.instance?.onAppLaunch()`         | After login / first frame          |
| Route       | `IamService.instance?.onRoute('/home')`      | `NavigatorObserver.didPush`        |
| Event       | `IamService.instance?.onEvent(name, params)` | Your analytics / tracking pipeline |

See [Quick start](quick-start.md#3-wire-the-triggers) for end-to-end
wiring examples and [JSON schema](json-schema.md) for the matching
`trigger.type` values (`on_launch`, `on_route`, `on_event`).
