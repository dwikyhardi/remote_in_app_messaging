import 'package:path_provider/path_provider.dart';

/// The folder for files the user never sees. The system keeps it until the app
/// is removed.
Future<String?> defaultStateFolder() async =>
    (await getApplicationSupportDirectory()).path;
