/// Whether [address] starts with a kind that runs code or reads files where
/// it is opened: `javascript:`, `data:`, `vbscript:` or `file:`.
///
/// Like browsers, it ignores case, and spaces, tabs, line breaks and other
/// control characters, wherever they are. The dashboard refuses the same
/// addresses before publishing; this keeps messages that are already live safe.
bool isUnsafeAddress(String address) {
  final bare = address
      .replaceAll(RegExp(r'[\s\x00-\x1f\x7f]'), '')
      .toLowerCase();
  final colon = bare.indexOf(':');
  return colon > 0 &&
      const {
        'javascript',
        'data',
        'vbscript',
        'file',
      }.contains(bare.substring(0, colon));
}

/// [address] when it can be shown as an image, else null.
String? usableImageAddress(String? address) =>
    address == null || address.isEmpty || isUnsafeAddress(address)
    ? null
    : address;
