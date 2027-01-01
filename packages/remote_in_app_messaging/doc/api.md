# Public API

## `IamService`

```dart
// Bootstrap (once, at app start).
IamService.init(bindings);

// Triggers.
IamService.instance?.onAppLaunch();
IamService.instance?.onRoute('/home');
IamService.instance?.onEvent('card_activated', {'status': 'success'});

// Cache & state.
IamService.instance?.invalidateCache();   // after Remote Config activation
await IamService.instance?.resetState();  // on logout / dev tooling
IamService.instance?.dispose();           // tests / logout
```

## Where the state is saved

Without a `store`, the package saves in the Hive box `iam_state`. The file is in
the application support folder of your app; a browser keeps it in IndexedDB. You
do not need to call `Hive.init`, and the package does not change the folder of
your own boxes. `Hive.deleteFromDisk()` also deletes this box once it is open.

The file is opened at the first trigger. When that fails, `logError` gets the
error, and messages still show, but nothing is saved until the app restarts.

Pass a `store` to `IamService.init` to change this:

- `InMemoryIamStateStore()` forgets everything when the app stops. Use it in
  widget tests: they do not wait for files, so no message would show.
- `await HiveIamStateStore.open()` uses the folder of your own Hive boxes. If your
  app already passes it, keep it: the default uses another folder on phones and
  computers, so people would start again from zero.
- Your own `IamStateStore`.

`HiveIamStateStore.open()` needs a `path`, or `Hive.init(...)` or
`Hive.initFlutter(...)` first. For `initFlutter`, add `hive_ce_flutter` to your
own `pubspec.yaml`. The store keeps working when your app closes or deletes its
Hive boxes. To use a box with a cipher, open it yourself and pass it to the
constructor, with a `reopen` function that opens it again:

```dart
Future<Box<Map>> open() =>
    Hive.openBox<Map>('iam_state', encryptionCipher: cipher);
final store = HiveIamStateStore(await open(), reopen: open);
```

## `IamHostBindings`

Your app implements this contract. Every member is explained in
[`iam_host_bindings.dart`](../lib/src/domain/iam_host_bindings.dart), and
[Quick start](quick-start.md) has a worked example.
