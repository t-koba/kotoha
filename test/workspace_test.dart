import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/workspace.dart';

void main() {
  test(
    'round-trips multilingual source and independent manual translations',
    () {
      final draft = TextWorkspaceDraft(
        sourceLanguage: 'ja',
        sourceText: 'こんにちは 👋',
        translations: const [
          ManualTranslationDraft(targetLanguage: 'en', text: 'Hello 👋'),
          ManualTranslationDraft(
            targetLanguage: 'fr',
            text: 'Bonjour 👋',
            needsReview: true,
          ),
        ],
      );

      final restored = TextWorkspaceDraft.fromJson(
        jsonDecode(jsonEncode(draft.toJson())),
      );

      expect(restored.translations.map((card) => card.needsReview), [
        false,
        true,
      ]);
      expect(restored.sourceText, 'こんにちは 👋');
      expect(restored.translations.map((entry) => entry.targetLanguage), [
        'en',
        'fr',
      ]);
      expect(restored.translations.map((entry) => entry.text), [
        'Hello 👋',
        'Bonjour 👋',
      ]);
      expect(restored.translations, hasLength(2));
    },
  );

  test('toJson converts each translation only when read', () {
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: 'source',
      translations: const [
        ManualTranslationDraft(targetLanguage: 'en', text: 'one'),
        ManualTranslationDraft(targetLanguage: 'fr', text: 'deux'),
      ],
    );
    final json = draft.toJson();
    final translations = json['translations'] as List;
    expect(translations, hasLength(2));
    expect(translations[0], isNot(same(translations[0])));
    expect(translations.map((card) => (card as Map)['text']), ['one', 'deux']);
    expect(jsonEncode(json), jsonEncode(draft.toJson()));
  });

  test('only v1 infers review from nonempty translations', () {
    final legacy = TextWorkspaceDraft.empty().toJson()
      ..['format_version'] = 1
      ..remove('glossary')
      ..['translations'] = [
        {'target_language': 'ja', 'text': ' '},
        {'target_language': 'en', 'text': ''},
      ];
    final migrated = TextWorkspaceDraft.fromJson(legacy);
    expect(migrated.translations.map((card) => card.needsReview), [
      true,
      false,
    ]);
    final current = migrated.toJson();
    expect(current['format_version'], 3);
    final card = migrated.translations.first.toJson();
    for (final invalid in [
      {...legacy, 'format_version': 2},
      {...current, 'format_version': 1},
      for (final field in [
        {'needs_review': 'true'},
        {'extra': false},
      ])
        {
          ...current,
          'translations': [
            {...card, ...field},
          ],
        },
    ]) {
      expect(() => TextWorkspaceDraft.fromJson(invalid), throwsFormatException);
    }
  });

  test('adds an empty glossary when reading v1 and v2 drafts', () {
    for (final version in [1, 2]) {
      final legacy = TextWorkspaceDraft.empty().toJson()
        ..['format_version'] = version
        ..remove('glossary');
      if (version == 1) {
        legacy['translations'] = [
          {'target_language': 'ja', 'text': ''},
        ];
      }
      final migrated = TextWorkspaceDraft.fromJson(legacy);
      expect(migrated.glossary, isEmpty);
      expect(migrated.toJson()['format_version'], 3);
    }
  });

  test('round-trips glossary terms and rejects malformed entries', () {
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: 'こんにちは',
      translations: const [
        ManualTranslationDraft(targetLanguage: 'en', text: 'Hello'),
      ],
      glossary: const [
        GlossaryTerm(
          term: 'こんにちは',
          rendering: 'Hello',
          sourceLanguage: 'ja',
          targetLanguage: 'en',
        ),
        GlossaryTerm(term: 'Kotoha'),
      ],
    );
    final restored = TextWorkspaceDraft.fromJson(
      jsonDecode(jsonEncode(draft.toJson())),
    );
    expect(restored.glossary, draft.glossary);

    final term = const GlossaryTerm(term: 'x').toJson();
    for (final invalid in [
      {...TextWorkspaceDraft.empty().toJson(), 'glossary': 'none'},
      {
        ...TextWorkspaceDraft.empty().toJson(),
        'glossary': ['x'],
      },
      {
        ...TextWorkspaceDraft.empty().toJson(),
        'glossary': [
          {...term, 'term': ''},
        ],
      },
      {
        ...TextWorkspaceDraft.empty().toJson(),
        'glossary': [
          {...term, 'rendering': 1},
        ],
      },
      {
        ...TextWorkspaceDraft.empty().toJson(),
        'glossary': [
          {...term, 'extra': ''},
        ],
      },
    ]) {
      expect(() => TextWorkspaceDraft.fromJson(invalid), throwsFormatException);
    }
  });

  test('rejects unsupported formats and empty translation collections', () {
    final invalid = TextWorkspaceDraft.empty().toJson()..['format_version'] = 4;
    expect(() => TextWorkspaceDraft.fromJson(invalid), throwsFormatException);

    // A double that compares numerically equal to the int version is not a
    // supported format version; every other scalar field is strictly typed.
    final doubleVersion = TextWorkspaceDraft.empty().toJson()
      ..['format_version'] = 3.0;
    expect(
      () => TextWorkspaceDraft.fromJson(doubleVersion),
      throwsFormatException,
    );

    final noTranslations = TextWorkspaceDraft.empty().toJson()
      ..['translations'] = [];
    expect(
      () => TextWorkspaceDraft.fromJson(noTranslations),
      throwsFormatException,
    );
  });

  test('snapshots and protects the translation collection', () {
    final supplied = <ManualTranslationDraft>[
      const ManualTranslationDraft(targetLanguage: 'en', text: 'Hello'),
    ];
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: 'こんにちは',
      translations: supplied,
    );

    supplied.add(
      const ManualTranslationDraft(targetLanguage: 'fr', text: 'Bonjour'),
    );
    expect(draft.translations, hasLength(1));
    expect(draft.translations.single.targetLanguage, 'en');
    expect(
      () => draft.translations.add(
        const ManualTranslationDraft(targetLanguage: 'de', text: 'Hallo'),
      ),
      throwsUnsupportedError,
    );
    expect(
      () => draft.glossary.add(const GlossaryTerm(term: 'x')),
      throwsUnsupportedError,
    );
  });

  test('freezes supplied translations against caller mutation', () {
    final supplied = _MutableTranslationDraft(
      targetLanguage: 'en',
      text: 'Hello',
    );
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: 'こんにちは',
      translations: [supplied],
    );
    final before = draft.toJson();

    supplied.language = 'ja';
    supplied.body = 'Goodbye';

    expect(draft.toJson(), before);
    expect(draft.translations.single.runtimeType, ManualTranslationDraft);
    final restored = TextWorkspaceDraft.fromJson(before);
    expect(restored.toJson(), before);
  });
}

class _MutableTranslationDraft extends ManualTranslationDraft {
  _MutableTranslationDraft({
    required super.targetLanguage,
    required super.text,
  });

  String language = 'en';
  String body = 'Hello';

  @override
  String get targetLanguage => language;

  @override
  String get text => body;

  @override
  Map<String, Object> toJson() => {
    'target_language': targetLanguage,
    'text': text,
    'unexpected': 'caller content',
  };
}
