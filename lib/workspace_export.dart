import './workspace.dart';

/// Header of the reversible plain-text workspace format.
const String _workspaceExportHeader = 'Kotoha workspace export v4';

// Every field is escaped onto one line, so no field can mimic a structural
// line. This is what makes the format reversible: unlike v1, a verbatim text
// body cannot split into extra fields when parsed.
String _escape(String value) {
  final buffer = StringBuffer();
  for (var index = 0; index < value.length; index++) {
    final unit = value.codeUnitAt(index);
    if (unit >= 0xD800 && unit <= 0xDFFF) {
      final next = index + 1 < value.length ? value.codeUnitAt(index + 1) : 0;
      if (unit <= 0xDBFF && next >= 0xDC00 && next <= 0xDFFF) {
        // A pair is one supplementary character: emit its units unchanged.
        buffer
          ..writeCharCode(unit)
          ..writeCharCode(next);
        index++;
      } else {
        // Unpaired surrogates cannot survive UTF-8 encoding, which replaces
        // them with U+FFFD. Carry them as fixed-width ASCII escapes instead.
        buffer.write(
          '\\u${unit.toRadixString(16).toUpperCase().padLeft(4, '0')}',
        );
      }
      continue;
    }
    switch (unit) {
      case 0x5C:
        buffer.write('\\\\');
      case 0x0D:
        buffer.write('\\r');
      case 0x0A:
        buffer.write('\\n');
      case 0x00:
        // A raw NUL terminates CF_UNICODETEXT on Windows, truncating the copy.
        buffer.write('\\0');
      default:
        buffer.writeCharCode(unit);
    }
  }
  return buffer.toString();
}

int? _hexDigit(String character) {
  final unit = character.codeUnitAt(0);
  if (unit >= 0x30 && unit <= 0x39) return unit - 0x30;
  if (unit >= 0x41 && unit <= 0x46) return unit - 0x41 + 10;
  if (unit >= 0x61 && unit <= 0x66) return unit - 0x61 + 10;
  return null;
}

String _unescape(String value) {
  final buffer = StringBuffer();
  for (var index = 0; index < value.length; index++) {
    final character = value[index];
    if (character != '\\') {
      buffer.write(character);
      continue;
    }
    if (index + 1 >= value.length) {
      throw const FormatException('Incomplete escape in workspace export.');
    }
    final escaped = value[++index];
    switch (escaped) {
      case '\\':
        buffer.write('\\');
      case 'r':
        buffer.write('\r');
      case 'n':
        buffer.write('\n');
      case '0':
        buffer.write('\u0000');
      case 'u':
        if (index + 4 >= value.length) {
          throw const FormatException(
            'Incomplete \\u escape in workspace export.',
          );
        }
        var codeUnit = 0;
        for (var digit = 0; digit < 4; digit++) {
          final hex = _hexDigit(value[++index]);
          if (hex == null) {
            throw const FormatException(
              'Invalid \\u escape in workspace export.',
            );
          }
          codeUnit = codeUnit * 16 + hex;
        }
        buffer.writeCharCode(codeUnit);
      default:
        throw const FormatException('Unknown escape in workspace export.');
    }
  }
  return buffer.toString();
}

/// Replaces unpaired UTF-16 code units with U+FFFD for editor display.
///
/// Valid surrogate pairs are kept. Returns [value] unchanged when no repair is
/// needed, so callers do not allocate for ordinary text.
String replaceUnpairedSurrogates(String value) {
  StringBuffer? repaired;
  for (var index = 0; index < value.length; index++) {
    final unit = value.codeUnitAt(index);
    if (unit >= 0xD800 && unit <= 0xDFFF) {
      final next = index + 1 < value.length ? value.codeUnitAt(index + 1) : 0;
      if (unit <= 0xDBFF && next >= 0xDC00 && next <= 0xDFFF) {
        if (repaired != null) {
          repaired
            ..writeCharCode(unit)
            ..writeCharCode(next);
        }
        index++;
        continue;
      }
      repaired ??= StringBuffer(value.substring(0, index));
      repaired.writeCharCode(0xFFFD);
      continue;
    }
    repaired?.writeCharCode(unit);
  }
  return repaired?.toString() ?? value;
}

/// Prepares a parsed draft for editable text fields.
///
/// The codec itself is lossless; Flutter's text layout rejects unpaired
/// surrogates, so only this editor boundary replaces them with U+FFFD. Valid
/// surrogate pairs are kept as-is. Returns null when no field needs repair.
TextWorkspaceDraft? normalizeWorkspaceDraftForEditing(
  TextWorkspaceDraft draft,
) {
  String normalize(String value) => replaceUnpairedSurrogates(value);

  final sourceLanguage = normalize(draft.sourceLanguage);
  final sourceText = normalize(draft.sourceText);
  final translations = [
    for (final translation in draft.translations)
      translation.copyWith(
        targetLanguage: normalize(translation.targetLanguage),
        text: normalize(translation.text),
      ),
  ];
  final glossary = [
    for (final term in draft.glossary)
      term.copyWith(
        term: normalize(term.term),
        rendering: normalize(term.rendering),
        sourceLanguage: normalize(term.sourceLanguage),
        targetLanguage: normalize(term.targetLanguage),
      ),
  ];
  var changed =
      sourceLanguage != draft.sourceLanguage || sourceText != draft.sourceText;
  for (var index = 0; index < translations.length; index++) {
    if (translations[index].targetLanguage !=
            draft.translations[index].targetLanguage ||
        translations[index].text != draft.translations[index].text) {
      changed = true;
      break;
    }
  }
  for (var index = 0; index < glossary.length && !changed; index++) {
    changed = glossary[index] != draft.glossary[index];
  }
  if (!changed) return null;
  return draft.copyWith(
    sourceLanguage: sourceLanguage,
    sourceText: sourceText,
    translations: translations,
    glossary: glossary,
  );
}

String _field(String line, String prefix) {
  if (!line.startsWith(prefix)) {
    throw const FormatException('Unexpected field in workspace export.');
  }
  return _unescape(line.substring(prefix.length));
}

/// Renders the whole in-memory workspace as one portable, reversible document.
String formatWorkspaceExport(TextWorkspaceDraft draft) {
  final lines = <String>[
    _workspaceExportHeader,
    'Source language: ${_escape(draft.sourceLanguage)}',
    'Source text: ${_escape(draft.sourceText)}',
  ];
  for (final term in draft.glossary) {
    lines
      ..add('Glossary term: ${_escape(term.term)}')
      ..add('Glossary rendering: ${_escape(term.rendering)}')
      ..add('Glossary source language: ${_escape(term.sourceLanguage)}')
      ..add('Glossary target language: ${_escape(term.targetLanguage)}');
  }
  for (var index = 0; index < draft.translations.length; index++) {
    final card = draft.translations[index];
    lines
      ..add(
        'Translation ${index + 1} language: '
        '${_escape(card.targetLanguage)}',
      )
      ..add('Translation text: ${_escape(card.text)}')
      ..add('Needs review: ${card.needsReview}');
  }
  return '${lines.join('\n')}\n';
}

/// Parses a document produced by [formatWorkspaceExport].
///
/// Also accepts v3 and v2, which carry no glossary. v2 flags every nonempty
/// translation for review.
/// Rejects any other version, shape or escape with a [FormatException] rather
/// than guessing field boundaries.
TextWorkspaceDraft parseWorkspaceExport(String text) {
  // Field content always escapes CR/LF, so raw CRLF can only be a structural
  // line ending (for example, a Windows text editor re-saving the export).
  // Normalize that transport artifact; a remaining raw CR is malformed.
  text = text.replaceAll('\r\n', '\n');
  if (text.contains('\r')) {
    throw const FormatException(
      'Unexpected carriage return in workspace export.',
    );
  }
  if (!text.endsWith('\n')) {
    throw const FormatException('Workspace export must end with a newline.');
  }
  final lines = text.substring(0, text.length - 1).split('\n');
  final version = switch (lines.first) {
    _workspaceExportHeader => 4,
    'Kotoha workspace export v3' => 3,
    'Kotoha workspace export v2' => 2,
    _ => throw const FormatException('Unsupported workspace export version.'),
  };
  final legacy = version == 2;
  final width = legacy ? 2 : 3;
  final glossary = <GlossaryTerm>[];
  var next = 3;
  while (version >= 4 &&
      next < lines.length &&
      lines[next].startsWith('Glossary term: ')) {
    if (next + 3 >= lines.length) {
      throw const FormatException('Incomplete workspace export.');
    }
    glossary.add(
      GlossaryTerm(
        term: _field(lines[next], 'Glossary term: '),
        rendering: _field(lines[next + 1], 'Glossary rendering: '),
        sourceLanguage: _field(lines[next + 2], 'Glossary source language: '),
        targetLanguage: _field(lines[next + 3], 'Glossary target language: '),
      ),
    );
    next += 4;
  }
  final remaining = lines.length - next;
  if (remaining < width || remaining % width != 0) {
    throw const FormatException('Incomplete workspace export.');
  }

  final translations = <ManualTranslationDraft>[];
  for (var i = next; i < lines.length; i += width) {
    final language = _field(
      lines[i],
      'Translation ${translations.length + 1} language: ',
    );
    final body = _field(lines[i + 1], 'Translation text: ');
    final needsReview = legacy
        ? body.isNotEmpty
        : switch (lines[i + 2]) {
            'Needs review: true' => true,
            'Needs review: false' => false,
            _ => throw const FormatException('Invalid workspace review state.'),
          };
    translations.add(
      ManualTranslationDraft(
        targetLanguage: language,
        text: body,
        needsReview: needsReview,
      ),
    );
  }
  return TextWorkspaceDraft(
    sourceLanguage: _field(lines[1], 'Source language: '),
    sourceText: _field(lines[2], 'Source text: '),
    translations: translations,
    glossary: glossary,
  );
}
