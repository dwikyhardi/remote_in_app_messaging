import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'support/host.dart';

void main() {
  late Host host;
  late IamMessageRepository repository;

  setUp(() {
    host = Host([message('old')]);
    repository = IamMessageRepository(bindings: host);
  });

  Future<String> loadedId() async => (await repository.load()).single.id;

  test('invalidate() during a load drops what that load brings', () async {
    final oldPayload = host.payload;
    final gate = Completer<String>();
    host.onLoad = () => gate.future;
    final running = loadedId();

    host
      ..onLoad = null
      ..messages = [message('new')];
    repository.invalidate();
    expect(await loadedId(), 'new');

    gate.complete(oldPayload);
    expect(await running, 'old');
    expect(await loadedId(), 'new');
  });

  test('a load that throws before its first await is tried again', () async {
    final broken = _ThrowsOnce([message('new')]);
    repository = IamMessageRepository(bindings: broken);

    await expectLater(repository.load(), throwsStateError);

    expect(await loadedId(), 'new');
  });
}

class _ThrowsOnce extends Host {
  _ThrowsOnce(super.messages);

  bool thrown = false;

  @override
  Future<String> loadMessagesJson() {
    if (thrown) return super.loadMessagesJson();
    thrown = true;
    throw StateError('not ready');
  }
}
