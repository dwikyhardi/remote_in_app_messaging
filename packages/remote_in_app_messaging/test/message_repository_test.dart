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
}
