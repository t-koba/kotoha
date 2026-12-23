import 'dart:typed_data';

import 'package:archive/archive.dart';

/// A zip package whose parts are read with a bound on their uncompressed size.
///
/// Document importers bound the picked file, but a small zip can expand far
/// beyond it, so each part is checked against [maxPartBytes] before and after
/// it is decompressed.
class ZipPackage {
  ZipPackage._(this._archive, this.maxPartBytes);

  /// Opens [bytes], throwing a [FormatException] when it is not a zip package.
  factory ZipPackage.open(Uint8List bytes, {required int maxPartBytes}) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } on Exception {
      throw const FormatException('Not a zip package.');
    }
    return ZipPackage._(archive, maxPartBytes);
  }

  final Archive _archive;

  /// Upper bound on the uncompressed size of one part.
  final int maxPartBytes;

  /// The names of the file parts, in archive order.
  Iterable<String> get partNames =>
      _archive.files.where((file) => file.isFile).map((file) => file.name);

  /// Reads the part named [name], or null when the package has no such part.
  ///
  /// Throws a [FormatException] when the uncompressed part is larger than
  /// [maxPartBytes].
  Uint8List? readPart(String name) {
    for (final file in _archive.files) {
      if (file.name != name || !file.isFile) continue;
      if (file.size > maxPartBytes) {
        throw const FormatException('The part is too large.');
      }
      final data = file.readBytes();
      if (data == null || data.length > maxPartBytes) {
        throw const FormatException('The part is too large.');
      }
      return data;
    }
    return null;
  }
}
