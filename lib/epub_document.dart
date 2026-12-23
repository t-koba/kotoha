import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'html_document.dart';
import 'src/zip_package.dart';

/// Upper bound on the uncompressed size of one part read from an EPUB package.
///
/// The import path bounds the compressed file, but a small zip can expand far
/// beyond it, so a part is checked against this limit before and after it is
/// decompressed.
const maxEpubPartBytes = 16 * 1024 * 1024;

/// Upper bound on the uncompressed bytes read from one EPUB publication.
///
/// The per-part bound alone would allow a spine of many large parts, so the
/// parts read for the text are also bounded in total.
const maxEpubTotalBytes = 32 * 1024 * 1024;

/// An EPUB package that cannot be read as document text.
///
/// Extends [FormatException] so import callers treat it like any other
/// malformed document and keep the current draft.
class EpubDocumentException extends FormatException {
  const EpubDocumentException(super.message);
}

/// Extracts editable text from an EPUB publication.
///
/// The spine's reading order is kept: each content document goes through the
/// HTML reader, so headings, lists, tables, quotes and links keep their
/// structure, and chapters are separated by a blank line. Navigation
/// documents, stylesheets, images and media are not read, and encrypted
/// content is not decrypted.
///
/// Throws [EpubDocumentException] when [bytes] is not a zip package with a
/// readable package document, or when a part is larger than [maxPartBytes] or
/// the parts read exceed [maxTotalBytes].
String epubDocumentText(
  Uint8List bytes, {
  int maxPartBytes = maxEpubPartBytes,
  int maxTotalBytes = maxEpubTotalBytes,
}) {
  final ZipPackage package;
  try {
    package = ZipPackage.open(bytes, maxPartBytes: maxPartBytes);
  } on FormatException catch (e) {
    throw EpubDocumentException(e.message);
  }
  final packagePath = _packagePath(package);
  final document = _xmlPart(package, packagePath);
  final root = document.rootElement;

  final manifest = <String, String>{};
  for (final item in _elements(root, 'item')) {
    final id = item.getAttribute('id');
    final href = item.getAttribute('href');
    if (id == null || href == null) continue;
    final mediaType = item.getAttribute('media-type') ?? '';
    final properties = (item.getAttribute('properties') ?? '').split(' ');
    if (properties.contains('nav')) continue;
    if (mediaType.isEmpty ||
        mediaType == 'application/xhtml+xml' ||
        mediaType == 'text/html') {
      manifest[id] = href;
    }
  }

  final chapters = <String>[];
  var totalBytes = 0;
  for (final itemref in _elements(root, 'itemref')) {
    // Non-linear spine entries are auxiliary content, not reading order.
    if (itemref.getAttribute('linear') == 'no') continue;
    final href = manifest[itemref.getAttribute('idref')];
    if (href == null) continue;
    final part = _part(package, _resolve(packagePath, href));
    if (part == null) continue;
    totalBytes += part.length;
    if (totalBytes > maxTotalBytes) {
      throw const EpubDocumentException('The publication is too large.');
    }
    final text = htmlDocumentText(_utf8(part));
    if (text.trim().isEmpty) continue;
    chapters.add(text.trimRight());
  }
  if (chapters.isEmpty) return '';
  return '${chapters.join('\n\n')}\n';
}

/// The package document path from the container, or any OPF part in the zip.
String _packagePath(ZipPackage package) {
  final container = _part(package, 'META-INF/container.xml');
  if (container != null) {
    try {
      final document = XmlDocument.parse(
        utf8.decode(container, allowMalformed: true),
      );
      for (final rootfile in _elements(document.rootElement, 'rootfile')) {
        final path = rootfile.getAttribute('full-path');
        if (path != null && path.isNotEmpty) return path;
      }
    } on XmlException {
      // Fall through to the package search.
    }
  }
  for (final name in package.partNames) {
    if (name.toLowerCase().endsWith('.opf')) return name;
  }
  throw const EpubDocumentException('No package document.');
}

XmlDocument _xmlPart(ZipPackage package, String path) {
  final part = _part(package, path);
  if (part == null) throw EpubDocumentException('No $path part.');
  try {
    return XmlDocument.parse(_utf8(part));
  } on XmlException {
    throw EpubDocumentException('The $path part is not XML.');
  }
}

Uint8List? _part(ZipPackage package, String name) {
  try {
    return package.readPart(name);
  } on FormatException catch (e) {
    throw EpubDocumentException(e.message);
  }
}

String _utf8(Uint8List bytes) {
  try {
    return utf8.decode(bytes, allowMalformed: false);
  } on FormatException {
    throw const EpubDocumentException('A part is not UTF-8.');
  }
}

/// Resolves a manifest href against the package document path.
///
/// Segments are joined decoded, because zip part names are not percent-encoded.
String _resolve(String packagePath, String href) =>
    Uri.parse(packagePath).resolve(href).pathSegments.join('/');

Iterable<XmlElement> _elements(XmlElement root, String name) => root.descendants
    .whereType<XmlElement>()
    .where((element) => element.name.local == name);
