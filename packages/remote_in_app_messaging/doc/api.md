# Public API

## `IamService`

```dart
// Bootstrap (once, at app start).
IamService.init(bindings, store: await HiveIamStateStore.open());

// Triggers.
IamService.instance?.onAppLaunch();
IamService.instance?.onRoute('/home');
IamService.instance?.onEvent('card_activated', {'status': 'success'});

// Cache & state.
IamService.instance?.invalidateCache();   // after Remote Config activation
await IamService.instance?.resetState();  // on logout / dev tooling
IamService.instance?.dispose();           // tests / logout
```

`HiveIamStateStore.open()` needs `Hive.init(...)` or `Hive.initFlutter(...)`
first. For `initFlutter`, add `hive_ce_flutter` to your own `pubspec.yaml`. The store keeps working when your app closes or deletes its Hive boxes. To
use a box with a cipher or a folder of its own, open it yourself and pass it to
the constructor, with a `reopen` function that opens it again:

```dart
Future<Box<Map>> open() =>
    Hive.openBox<Map>('iam_state', encryptionCipher: cipher);
final store = HiveIamStateStore(await open(), reopen: open);
```

## `IamHostBindings`

Your app implements this contract. Every member is explained in
[`iam_host_bindings.dart`](../lib/src/domain/iam_host_bindings.dart), and
[Quick start](quick-start.md) has a worked example.
