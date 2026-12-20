import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

// dart:io cannot set rights, and the container has no chmod program.

@Native<Void Function(Uint32)>(symbol: 'umask')
external void _umask(int mask);

@Native<Int Function(Pointer<Uint8>, Uint32)>(symbol: 'chmod', isLeaf: true)
external int _chmod(Pointer<Uint8> path, int mode);

final bool _hasRights = Platform.isLinux || Platform.isMacOS;

/// From now on, only the user that runs the program can read the files and
/// folders it creates.
void keepNewFilesPrivate() {
  if (_hasRights) _umask(0x3F); // 0077
}

/// The same for the file at [path], if there is one and it is ours.
void makePrivate(String path) {
  if (!_hasRights) return;
  _chmod(Uint8List.fromList([...utf8.encode(path), 0]).address, 0x180); // 0600
}
