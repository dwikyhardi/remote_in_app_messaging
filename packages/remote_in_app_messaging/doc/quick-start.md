# Quick start (5 minutes)

Wire `remote_in_app_messaging` into your app in three steps.

## 1. Implement `IamHostBindings`

This is your single integration point. Plug in your remote config, analytics,
logging, navigation and URL-opening code.

```dart
class MyIamHostBindings extends IamHostBindings {
  MyIamHostBindings(this.remoteConfig, this.analytics, this.navigatorKey);

  final FirebaseRemoteConfig remoteConfig;
  final MyAnalytics analytics;
  @override
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  Future<String> loadMessagesJson() async =>
      remoteConfig.getString('in_app_messages');

  @override
  bool isEnabled() => remoteConfig.getBool('iam_enabled');

  @override
  IamUserContext currentUser() => IamUserContext(
        userId: session.userId,
        platform: Platform.isIOS ? 'ios' : 'android',
        env: kReleaseMode ? 'production' : 'development',
        appVersion: packageInfo.version,
        // organizationId / roles if you use them, and anything else you want
        // to target, under names of your own:
        attributes: {'plan': session.plan, 'points': session.points},
      );

  @override
  void trackEvent(String name, Map<String, dynamic> params) =>
      analytics.logEvent(name: name, parameters: params);

  @override
  Future<bool> openDeepLink(String url)    => router.push(url);
  @override
  Future<bool> openExternalUrl(String url) => launchUrlString(url);

  @override
  void logInfo(String msg, {Map<String, Object?>? data}) => log.i(msg, data);
  @override
  void logError(Object e, [StackTrace? s, String? ctx]) => log.e(e, s, ctx);
}
```

## 2. Initialize the service

```dart
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final navKey = GlobalKey<NavigatorState>();

  IamService.init(
    MyIamHostBindings(remoteConfig, analytics, navKey),
    // Optional: inject a Hive-backed store for production persistence.
    // store: await HiveIamStateStore.open(), after Hive.init(...).
  );

  runApp(MyApp(navigatorKey: navKey));
}
```

## 3. Wire the triggers

```dart
// After login / app ready:
await IamService.instance?.onAppLaunch();

// In a NavigatorObserver:
class IamRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route route, Route? prev) {
    final name = route.settings.name;
    if (name != null) IamService.instance?.onRoute(name);
  }
}

// In your analytics/tracking layer:
void track(String name, Map<String, dynamic> params) {
  analytics.logEvent(name: name, parameters: params);
  IamService.instance?.onEvent(name, params);
}

// After a Remote Config activation:
IamService.instance?.invalidateCache();
```

That's it — messages now flow from Remote Config to the user.

## Load messages from the dashboard

The [dashboard](https://github.com/dwikyhardi/remote_in_app_messaging/tree/main/apps/dashboard)
is a web page you host yourself to write, preview and publish messages. Your app
can read them in two ways. Choose one.

### From the dashboard's JSON link

Every environment in the dashboard has its own link. This version of
`loadMessagesJson` asks for a new copy only when something changed, keeps the
last good copy on the device, and uses that copy when the server is unreachable
or answers badly. It needs two packages:
`flutter pub add http shared_preferences`.

```dart
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MyIamHostBindings extends IamHostBindings {
  // Keep the other members from step 1 here.

  final _messagesUrl = Uri.parse(
    'https://iam.example.com/v1/shop/production/messages.json',
  );

  // Leave this empty when the environment does not ask for a read token.
  static const _readToken = '';

  @override
  Future<String> loadMessagesJson() async {
    final storage = SharedPreferencesAsync();
    final storageKey = 'iam_messages $_messagesUrl';
    List<String>? saved; // The ETag and the JSON of the last good answer.
    try {
      saved = await storage.getStringList(storageKey);
      final response = await http
          .get(
            _messagesUrl,
            headers: {
              if (_readToken.isNotEmpty) 'Authorization': 'Bearer $_readToken',
              'If-None-Match': ?saved?[0],
            },
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final json = utf8.decode(response.bodyBytes);
        jsonDecode(json); // Throws when this is a Wi-Fi login page, not JSON.
        saved = [response.headers['etag'] ?? '', json];
        await storage.setStringList(storageKey, saved);
      } else if (response.statusCode != 304) {
        logError('In-app messages: HTTP ${response.statusCode}');
      }
    } catch (error, stackTrace) {
      logError(error, stackTrace, 'loadMessagesJson');
    }
    return saved?[1] ?? '{"version":1,"messages":[]}';
  }
}
```

The package calls `loadMessagesJson` at the first trigger and then keeps the
result in memory. To pick up new messages, call `invalidateCache()`: the next
trigger loads them again. When the app comes back to the screen is a good moment:

```dart
// In main(), after WidgetsFlutterBinding.ensureInitialized():
AppLifecycleListener(
  onResume: () => IamService.instance?.invalidateCache(),
);
```

This costs little, because an unchanged answer is a short `304` without the
messages. Do not call it on every route change: the next trigger then waits for
the server, up to the 5 seconds above.

Two things to know:

- **A read token in an app is not a secret.** Anyone can take it out of the
  installed app. It keeps casual visitors and search engines away, so never put
  anything private in a message. You can delete a token in the dashboard, but
  installed apps that use it then keep showing their last saved messages.
- Android release builds need
  `<uses-permission android:name="android.permission.INTERNET"/>` in
  `android/app/src/main/AndroidManifest.xml`.

### From Firebase Remote Config

The dashboard can also send the published messages to a Remote Config parameter.
Remote Config then does the downloading and keeps its own copy on the device:

```dart
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/widgets.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

final remoteConfig = FirebaseRemoteConfig.instance;

/// Call this once, after Firebase.initializeApp().
Future<void> startRemoteConfig() async {
  await remoteConfig.setConfigSettings(
    RemoteConfigSettings(
      fetchTimeout: const Duration(seconds: 10),
      minimumFetchInterval: const Duration(hours: 1),
    ),
  );
  // Used until the first download succeeds.
  await remoteConfig.setDefaults(const {
    'in_app_messages': '{"version":1,"messages":[]}',
  });
  await refreshMessages();
}

/// Call this again when the app comes back to the screen.
Future<void> refreshMessages() async {
  try {
    await remoteConfig.fetchAndActivate();
  } catch (error) {
    // Offline, for example. The values activated last stay in use.
    debugPrint('Remote Config: $error');
  }
  IamService.instance?.invalidateCache();
}

class MyIamHostBindings extends IamHostBindings {
  // Keep the other members from step 1 here.

  @override
  Future<String> loadMessagesJson() async =>
      remoteConfig.getString('in_app_messages');
}
```

`fetchAndActivate` downloads at most once per `minimumFetchInterval` and
otherwise uses the copy it has, so a new message can take that long to arrive.
Firebase limits how often a device may fetch: use a short interval only while
testing.

## Next steps

- [Triggers](triggers.md) — how launch / route / event hooks behave.
- [JSON schema](json-schema.md) — payload format and supported layouts.
- [Targeting, frequency & schedule](targeting-and-frequency.md) —
  audience and rate-limit controls + CTA actions.
- [Styling via JSON](styling.md) — full visual customization from the
  remote payload.
- [Public API](api.md) — `IamService` and the full `IamHostBindings`
  contract.
