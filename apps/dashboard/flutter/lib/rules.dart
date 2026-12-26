/// The rules of the server and of the Flutter package, for the web page.
///
/// `tool/build.sh` compiles this to JavaScript. JSON goes in and out as text,
/// so both sides read it the same way. `web/src/rules.ts` has the types.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';

import 'rules/answers.dart';
import 'rules/json_text.dart';
import 'rules/words.dart';

void main() {
  globalContext['iamRules'] = JSObject()
    ..['fields'] = fields.toJS
    ..['inspect'] = inspect.toJS
    ..['checkAll'] = checkAll.toJS
    ..['statuses'] = statuses.toJS
    ..['diff'] = diff.toJS
    ..['equals'] = equals.toJS
    ..['label'] = fieldLabel.toJS
    ..['parseNumber'] = readNumber.toJS
    ..['findLoss'] = findLoss.toJS
    ..['date'] = readDate.toJS
    ..['color'] = colorDigits.toJS
    ..['known'] = known.toJS
    ..['audience'] = _audience.toJS;
}

JSPromise<JSString> _audience(String question) =>
    audience(question).then((text) => text.toJS).toJS;
