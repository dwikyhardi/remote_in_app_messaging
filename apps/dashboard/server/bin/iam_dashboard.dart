import 'dart:io';

import 'package:iam_dashboard_server/src/cli.dart';

Future<void> main(List<String> args) async {
  final code = await run(args);
  await stdout.flush();
  await stderr.flush();
  exit(code);
}
