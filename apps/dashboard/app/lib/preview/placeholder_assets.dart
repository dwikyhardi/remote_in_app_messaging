import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Stands in for the files of the developer's own app, which the dashboard does
/// not have: every picture is a grey box with its path.
class PlaceholderAssets extends CachingAssetBundle {
  static const _size = Size(640, 360);

  @override
  Future<ByteData> load(String key) async {
    // Flutter asks for the list of files first. An empty list is fine.
    final list = const StandardMessageCodec().encodeMessage(
      <String, Object>{},
    )!;
    if (key == 'AssetManifest.bin') return list;
    if (key == 'AssetManifest.bin.json') {
      return _bytes(jsonEncode(base64Encode(Uint8List.sublistView(list))));
    }
    if (key.toLowerCase().endsWith('.svg')) return _bytes(_svg(key));
    return await _png(key);
  }

  ByteData _bytes(String text) => ByteData.sublistView(utf8.encode(text));

  String _svg(String path) {
    final text = const HtmlEscape().convert(path);
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 360">'
        '<rect width="640" height="360" fill="#CFD4DA"/>'
        '<text x="320" y="190" font-size="28" text-anchor="middle" '
        'fill="#3C434B">$text</text></svg>';
  }

  Future<ByteData> _png(String path) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawRect(Offset.zero & _size, Paint()..color = const Color(0xFFCFD4DA));
    final text = TextPainter(
      text: TextSpan(
        text: path,
        style: const TextStyle(color: Color(0xFF3C434B), fontSize: 28),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 6,
      ellipsis: '…',
    )..layout(minWidth: _size.width - 40, maxWidth: _size.width - 40);
    text
      ..paint(canvas, Offset(20, (_size.height - text.height) / 2))
      ..dispose();
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      _size.width.toInt(),
      _size.height.toInt(),
    );
    picture.dispose();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return png!;
  }
}
