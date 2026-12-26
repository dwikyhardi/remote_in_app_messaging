import 'package:flutter_test/flutter_test.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

class _StubBindings extends Fake implements IamHostBindings {}

void main() {
  test('IamService.init replaces and disposes prior singleton', () {
    final first = IamService.init(_StubBindings());
    expect(IamService.instance, same(first));

    final second = IamService.init(_StubBindings());
    expect(IamService.instance, same(second));
    expect(IamService.instance, isNot(same(first)));

    second.dispose();
    expect(IamService.instance, isNull);
  });
}
