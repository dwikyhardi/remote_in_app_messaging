import 'package:material_ui/material_ui.dart';

const _palette = [
  0xFFFFFFFF, 0xFFE0E0E0, 0xFF9E9E9E, 0xFF424242, 0xFF000000, //
  0xFFD32F2F, 0xFFF57C00, 0xFFFBC02D, 0xFF388E3C, 0xFF00796B,
  0xFF1976D2, 0xFF303F9F, 0xFF7B1FA2, 0xFFC2185B, 0xFF5D4037,
];

/// Asks for a color. Gives `#RRGGBB`, or `#AARRGGBB` when the color is
/// see-through or [keepAlpha] is set, or null when the user cancels.
Future<String?> showColorPicker(
  BuildContext context, {
  required String title,
  required Color? color,
  required bool keepAlpha,
}) => showDialog<String>(
  context: context,
  builder: (_) => _ColorPicker(
    title: title,
    start: color ?? const Color(0xFF1976D2),
    keepAlpha: keepAlpha,
  ),
);

/// A small box in [color], or an empty one.
class ColorSwatchBox extends StatelessWidget {
  const ColorSwatchBox(this.color, {this.size = 24, super.key});

  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: Theme.of(context).colorScheme.outline),
    ),
    child: color == null ? Icon(Icons.palette_outlined, size: size - 8) : null,
  );
}

class _ColorPicker extends StatefulWidget {
  const _ColorPicker({
    required this.title,
    required this.start,
    required this.keepAlpha,
  });

  final String title;
  final Color start;
  final bool keepAlpha;

  @override
  State<_ColorPicker> createState() => _ColorPickerState();
}

class _ColorPickerState extends State<_ColorPicker> {
  late int _argb = widget.start.toARGB32();

  String _hex(int argb) => argb.toRadixString(16).padLeft(8, '0').toUpperCase();

  String get _result {
    final hex = _hex(_argb);
    final isSolid = hex.startsWith('FF');
    return '#${isSolid && !widget.keepAlpha ? hex.substring(2) : hex}';
  }

  Widget _slider(String name, int shift) {
    final part = (_argb >> shift) & 0xFF;
    return Row(
      children: [
        SizedBox(width: 72, child: Text(name)),
        Expanded(
          child: Slider(
            max: 255,
            value: part.toDouble(),
            semanticFormatterCallback: (value) => '$name ${value.round()}',
            onChanged: (value) => setState(
              () => _argb += (value.round() - part) * (1 << shift),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ColorSwatchBox(Color(_argb), size: 48),
            Text(_result),
          ],
        ),
        Wrap(
          children: [
            for (final color in _palette)
              IconButton(
                tooltip: '#${_hex(color).substring(2)}',
                icon: ColorSwatchBox(Color(color)),
                // Keeps how see-through the color is.
                onPressed: () => setState(
                  () => _argb = _argb - (_argb & 0xFFFFFF) + (color & 0xFFFFFF),
                ),
              ),
          ],
        ),
        _slider('Red', 16),
        _slider('Green', 8),
        _slider('Blue', 0),
        _slider('Opacity', 24),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _result),
        child: const Text('Use this color'),
      ),
    ],
  );
}
