import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'zip_package.dart';

// Helpers shared by the package-based document readers (DOCX, PPTX, XLSX,
// EPUB, ODT). Each reader keeps its own exception type and wraps the
// [FormatException]s raised here at its entry point, so callers see one
// document-specific failure type.

/// A relationship declared by an OOXML part.
typedef Relationship = ({String id, String type, String target});

/// Reads the part [name] from [package], or null when it is absent.
///
/// A part that is malformed or larger than the package's bounds raises
/// [FormatException] from the shared [ZipPackage] reader.
Uint8List? partBytes(ZipPackage package, String name) => package.readPart(name);

/// Decodes [part] as strict UTF-8 and parses it as XML, naming [path] in the
/// failure message.
///
/// Throws [FormatException] when the bytes are not UTF-8 or not XML.
XmlDocument parseXmlPart(Uint8List part, String path) {
  final source = decodeUtf8(part, path);
  try {
    return XmlDocument.parse(source);
  } on XmlException {
    throw FormatException('The $path part is not XML.');
  }
}

/// Decodes [part] as strict UTF-8, naming [path] in the failure message.
///
/// Throws [FormatException] when the bytes are not UTF-8.
String decodeUtf8(Uint8List part, String path) {
  try {
    return utf8.decode(part, allowMalformed: false);
  } on FormatException {
    throw FormatException('The $path part is not UTF-8.');
  }
}

/// Reads and parses the XML part [path].
///
/// Throws [FormatException] when the part is missing, not UTF-8 or not XML.
XmlDocument readXmlPart(ZipPackage package, String path) {
  final part = partBytes(package, path);
  if (part == null) throw FormatException('No $path part.');
  return parseXmlPart(part, path);
}

/// The relationships declared by [path], empty when it has none.
List<Relationship> readRelationships(ZipPackage package, String path) {
  final part = partBytes(package, path);
  if (part == null) return const [];
  final document = parseXmlPart(part, path);
  final relationships = <Relationship>[];
  for (final element in descendantsNamed(
    document.rootElement,
    'Relationship',
  )) {
    final id = element.getAttribute('Id');
    final target = element.getAttribute('Target');
    if (id == null || target == null) continue;
    relationships.add((
      id: id,
      type: element.getAttribute('Type') ?? '',
      target: target,
    ));
  }
  return relationships;
}

/// The relationships part belonging to [path], beside a `_rels` directory.
String relationshipsPath(String path) {
  final slash = path.lastIndexOf('/');
  final directory = slash < 0 ? '' : path.substring(0, slash + 1);
  return '${directory}_rels/${path.substring(slash + 1)}.rels';
}

/// The `r:id` of an element that references a relationship, such as a slide
/// entry or a workbook sheet.
///
/// The plain `id` attribute is a different number and is never returned.
String? relationshipIdOf(XmlElement element) {
  for (final attribute in element.attributes) {
    if (attribute.name.local == 'id' && attribute.name.prefix == 'r') {
      return attribute.value;
    }
  }
  return null;
}

/// Resolves a relationship target against the part that declares it.
///
/// Segments are joined decoded, because zip part names are not percent-encoded.
String resolveTarget(String path, String target) =>
    Uri.parse(path).resolve(target).pathSegments.join('/');

/// All elements named [name] below [root], in document order.
Iterable<XmlElement> descendantsNamed(XmlElement root, String name) => root
    .descendants
    .whereType<XmlElement>()
    .where((element) => element.name.local == name);

/// The direct child elements of [parent] named [name].
Iterable<XmlElement> childrenNamed(XmlElement parent, String name) sync* {
  for (final child in parent.children) {
    if (child is XmlElement && child.name.local == name) yield child;
  }
}

/// The first direct child element of [parent] named [name], if any.
XmlElement? firstChildElement(XmlElement? parent, String name) {
  if (parent == null) return null;
  for (final element in childrenNamed(parent, name)) {
    return element;
  }
  return null;
}
