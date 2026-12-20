import 'package:flutter/semantics.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'address.dart';
import 'api.dart';
import 'browser.dart';
import 'dashboard.dart';
import 'preview/phone_preview.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // On the web, screen readers and browser tests see nothing without this.
  SemanticsBinding.instance.ensureSemantics();
  runApp(DashboardApp(client: http.Client(), base: Uri.base));
  WidgetsBinding.instance.addPostFrameCallback((_) => removeLoadingText());
}

class DashboardApp extends StatefulWidget {
  const DashboardApp({required this.client, required this.base, super.key});

  final http.Client client;

  /// Address of the dashboard itself.
  final Uri base;

  @override
  State<DashboardApp> createState() => _DashboardAppState();
}

class _DashboardAppState extends State<DashboardApp> {
  final _preview = PreviewController();
  late final _dashboard = Dashboard(Api(widget.client, widget.base), _preview);

  @override
  void dispose() {
    _dashboard.dispose();
    _preview.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'In-app messages',
    debugShowCheckedModeBanner: false,
    theme: dashboardTheme(Brightness.light),
    darkTheme: dashboardTheme(Brightness.dark),
    routerDelegate: _dashboard,
    routeInformationParser: const AddressParser(),
    builder: (context, child) => PreviewHost(
      controller: _preview,
      // Its own, so that notices do not also appear inside the phone.
      child: ScaffoldMessenger(child: child!),
    ),
  );
}
