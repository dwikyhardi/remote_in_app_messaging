import 'package:iam_dashboard_server/src/http.dart';
import 'package:iam_dashboard_server/src/passwords.dart';
import 'package:test/test.dart';

const _cheap =
    r'$argon2id$v=19$m=256,t=2,p=1$c29tZXNhbHQ'
    r'$nf65EOgLrQMR/uIPnA4rEsF5h7TKyQwu9U1bMCHGi/4';

void main() {
  // From test.c of the reference implementation,
  // https://github.com/P-H-C/phc-winner-argon2
  test('agrees with the official Argon2id test vectors', () {
    const large =
        r'$argon2id$v=19$m=65536,t=2,p=1$c29tZXNhbHQ'
        r'$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc';
    for (final vector in [_cheap, large]) {
      expect(verifyPassword('password', vector), isTrue, reason: vector);
      expect(verifyPassword('Password', vector), isFalse, reason: vector);
    }
  });

  test('a hash keeps its cost and a fresh salt, and checks', () {
    final hash = hashPassword('correct horse battery');
    expect(hash, startsWith(r'$argon2id$v=19$m=19456,t=2,p=1$'));
    expect(hash, isNot(hashPassword('correct horse battery')));
    expect(verifyPassword('correct horse battery', hash), isTrue);
    expect(verifyPassword('correct horse batterY', hash), isFalse);
  });

  test('a flood of logins is refused instead of queued without end', () async {
    final worker = PasswordWorker();
    final results = await Future.wait([
      for (var i = 0; i < 20; i++)
        worker
            .verify('password', _cheap)
            .then<Object>((ok) => ok, onError: (Object error) => error),
    ]);
    expect(results.where((result) => result == true), hasLength(8));
    expect(
      results.whereType<ApiError>().map((error) => error.status).toSet(),
      {429},
    );
    expect(await worker.verify('password', _cheap), isTrue);
    expect(await worker.verify('password', null), isFalse);
  });
}
