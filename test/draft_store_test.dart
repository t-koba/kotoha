import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_envelope.dart';
import 'package:kotoha/draft_file_store.dart';
import 'package:kotoha/draft_store.dart';
import 'package:kotoha/workspace.dart';
import 'package:kotoha/workspace_payload.dart';

import 'memory_draft_backend.dart';

// Test-only framing doubles: no real encryption or filesystem.
class _TagAead implements DraftEnvelopeAead {
  @override
  int get nonceLength => 12;

  @override
  int get tagLength => 16;

  @override
  Uint8List seal({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List plaintext,
  }) => Uint8List.fromList([
    ...plaintext,
    ..._tag(key, associatedData, plaintext),
  ]);

  @override
  Uint8List? open({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List ciphertextWithTag,
  }) {
    final length = ciphertextWithTag.length - tagLength;
    if (length < 0) return null;
    final ciphertext = Uint8List.sublistView(ciphertextWithTag, 0, length);
    final tag = _tag(key, associatedData, ciphertext);
    var difference = 0;
    for (var i = 0; i < tagLength; i++) {
      difference |= tag[i] ^ ciphertextWithTag[length + i];
    }
    return difference == 0 ? Uint8List.fromList(ciphertext) : null;
  }

  List<int> _tag(Uint8List key, Uint8List header, Uint8List ciphertext) => Hmac(
    sha256,
    key,
  ).convert([...header, ...ciphertext]).bytes.take(tagLength).toList();
}

enum _SealFault { shortTag, badTag, mutatePayload }

class _FaultyAead extends _TagAead {
  _FaultyAead(this.fault);
  final _SealFault fault;

  @override
  Uint8List seal({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List plaintext,
  }) {
    if (fault == _SealFault.shortTag) return Uint8List(1);
    if (fault == _SealFault.mutatePayload) {
      // Change "before" to "Before", still valid draft JSON.
      plaintext[plaintext.indexOf(0x62)] = 0x42;
    }
    final bytes = super.seal(
      key: key,
      nonce: nonce,
      associatedData: associatedData,
      plaintext: plaintext,
    );
    if (fault == _SealFault.badTag) bytes.last ^= 1;
    return bytes;
  }
}

class _MigrationCommitFailingBackend extends MemoryDraftBackend {
  bool failCommit = true;

  @override
  Future<void> writeAndCommit(String key, Uint8List bytes) async {
    if (pending.containsKey(key)) {
      throw const DraftFileStoreException(DraftFileFailure.savePending);
    }
    if (!failCommit) return super.writeAndCommit(key, bytes);
    pending[key] = Uint8List.fromList(bytes);
    throw const DraftFileStoreException(DraftFileFailure.commit);
  }
}

class _FaultyBackend extends MemoryDraftBackend {
  _FaultyBackend(this.fault);
  final DraftReadbackFailure fault;
  int writes = 0;
  int discards = 0;

  @override
  Future<void> writeAndCommit(String key, Uint8List bytes) async {
    writes++;
    await super.writeAndCommit(key, bytes);
    _damage(key);
  }

  @override
  Future<void> commitStaging(String key, Uint8List expected) async {
    writes++;
    await super.commitStaging(key, expected);
    _damage(key);
  }

  void _damage(String key) {
    switch (fault) {
      case DraftReadbackFailure.missing:
        committed.remove(key);
      case DraftReadbackFailure.mismatch:
        committed[key]!.last ^= 1;
      case DraftReadbackFailure.unreadable:
        failRead = true;
    }
  }

  @override
  Future<void> discardStaging(String key, {Uint8List? expected}) {
    discards++;
    return super.discardStaging(key, expected: expected);
  }
}

class _InvalidDraft extends _EditableDraft {
  @override
  Map<String, Object> toJson() => {};
}

class _CounterNonce implements DraftNonceGenerator {
  int _counter = 0;

  @override
  Uint8List next(int length) {
    final bytes = Uint8List(length);
    ByteData.sublistView(bytes).setUint32(0, _counter++, Endian.little);
    return bytes;
  }
}

class _EditableDraft extends TextWorkspaceDraft {
  _EditableDraft()
    : super(
        sourceLanguage: 'ja',
        sourceText: '',
        translations: [ManualTranslationDraft.empty()],
      );

  String edit = 'before';

  @override
  String get sourceText => edit;
}

void main() {
  test('payload limit counts exact UTF-8 wire bytes across chunks', () {
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: '月🌙e\u0301"\\\n\u0000\ud800' * 512,
      translations: [ManualTranslationDraft.empty()],
    );
    final expected = utf8.encode(jsonEncode(draft.toJson()));
    expect(encodeWorkspacePayload(draft), expected);
    expect(encodeWorkspacePayload(draft, maxBytes: expected.length), expected);
    for (final limit in [expected.length - 1, 0, -1]) {
      expect(
        () => encodeWorkspacePayload(draft, maxBytes: limit),
        throwsA(
          isA<FormatException>()
              .having(
                (e) => e.message,
                'message',
                'Draft payload exceeds byte limit.',
              )
              .having((e) => e.source, 'source', isNull),
        ),
      );
    }
  });

  const name = 'draft.envelope';
  final key = Uint8List.fromList([1, 2, 3, 4]);
  late MemoryDraftBackend backend;

  DraftStore build([Uint8List? suppliedKey]) => DraftStore(
    fileStore: DraftFileStore(backend: backend, name: name),
    envelope: DraftEnvelopeCodec(aead: _TagAead(), nonce: _CounterNonce()),
    key: suppliedKey ?? key,
  );

  TextWorkspaceDraft sample() => TextWorkspaceDraft(
    sourceLanguage: 'ja',
    sourceText: '月がきれいです。🌙',
    translations: const [
      ManualTranslationDraft(targetLanguage: 'en', text: 'The moon is lovely.'),
      ManualTranslationDraft(
        targetLanguage: 'fr',
        text: 'La lune est belle.',
        needsReview: true,
      ),
    ],
  );

  setUp(() {
    backend = MemoryDraftBackend();
  });

  test('saves and reopens a multilingual draft with edit integrity', () async {
    final store = build();
    expect(await store.load(), isNull);

    await store.save(sample(), expectedRevision: null);
    final snapshot = (await build().load())!;
    final first = snapshot.draft;
    expect(first.sourceLanguage, 'ja');
    expect(first.sourceText, '月がきれいです。🌙');
    expect(first.translations.map((entry) => entry.targetLanguage), [
      'en',
      'fr',
    ]);
    expect(first.translations.map((entry) => entry.text), [
      'The moon is lovely.',
      'La lune est belle.',
    ]);

    final edited = first.copyWith(
      translations: [
        first.translations[0],
        first.translations[1].copyWith(text: 'La lune est magnifique. 🌙'),
      ],
    );
    await store.save(edited, expectedRevision: snapshot.revision);
    final second = (await build().load())!.draft;
    expect(second.translations.map((card) => card.needsReview), [false, true]);
    expect(second.sourceText, '月がきれいです。🌙');
    expect(second.translations.map((entry) => entry.targetLanguage), [
      'en',
      'fr',
    ]);
    expect(second.translations.map((entry) => entry.text), [
      'The moon is lovely.',
      'La lune est magnifique. 🌙',
    ]);
  });

  Map<String, Object> legacyPayload(int version) {
    final value = sample().toJson()
      ..['format_version'] = version
      ..remove('glossary');
    if (version == 1) {
      value['translations'] = [
        for (final card in sample().translations)
          {'target_language': card.targetLanguage, 'text': card.text},
      ];
    }
    return value;
  }

  Uint8List seedLegacy(int version) {
    final sealed = build().envelope.seal(
      key: key,
      plaintext: Uint8List.fromList(
        utf8.encode(jsonEncode(legacyPayload(version))),
      ),
    );
    backend.committed[name] = sealed;
    return sealed;
  }

  test('load migrates v1 and v2 drafts to the current format', () async {
    for (final version in [1, 2]) {
      final sealed = seedLegacy(version);
      final legacyRevision = sha256.convert(sealed).toString();

      final snapshot = (await build().load())!;
      expect(snapshot.draft.sourceText, sample().sourceText);
      expect(snapshot.draft.translations.map((card) => card.targetLanguage), [
        'en',
        'fr',
      ]);
      expect(snapshot.draft.translations.map((card) => card.text), [
        'The moon is lovely.',
        'La lune est belle.',
      ]);
      // v1 has no review state: nonempty text is flagged. v2 keeps the
      // stored flags.
      expect(snapshot.draft.translations.map((card) => card.needsReview), [
        version == 1,
        true,
      ]);
      expect(snapshot.draft.glossary, isEmpty);

      expect(snapshot.revision, isNot(legacyRevision));
      expect(backend.committed[name], isNot(sealed));
      final stored = jsonDecode(
        utf8.decode(
          build().envelope.open(key: key, envelope: backend.committed[name]!),
        ),
      ) as Map<String, dynamic>;
      expect(stored['format_version'], TextWorkspaceDraft.currentFormatVersion);
      expect(stored['glossary'], isEmpty);

      // Already current: a later load does not rewrite again.
      final reloaded = (await build().load())!;
      expect(reloaded.revision, snapshot.revision);
      backend.committed.clear();
    }
  });

  test(
    'failed migration keeps the legacy draft readable and retries',
    () async {
      final sealed = seedLegacy(2);
      final legacyRevision = sha256.convert(sealed).toString();
      backend.saveError = StateError('synthetic write failure');

      final snapshot = (await build().load())!;
      expect(snapshot.draft.sourceText, sample().sourceText);
      expect(snapshot.revision, legacyRevision);
      expect(backend.committed[name], sealed);

      backend.saveError = null;
      final migrated = (await build().load())!;
      expect(migrated.draft.sourceText, sample().sourceText);
      expect(migrated.revision, isNot(legacyRevision));
      expect(backend.committed[name], isNot(sealed));
    },
  );

  test('failed migration commit leaves a reviewed recovery revision', () async {
    final failing = _MigrationCommitFailingBackend();
    backend = failing;
    final sealed = seedLegacy(2);
    final legacyRevision = sha256.convert(sealed).toString();
    final store = build();

    final snapshot = (await store.load())!;
    expect(snapshot.revision, legacyRevision);
    expect(failing.committed[name], sealed);
    final pendingRevision = (await store.pendingRevision())!;
    expect(pendingRevision, isNot(legacyRevision));
    expect(
      (await store.inspectPending())?.draft.sourceText,
      sample().sourceText,
    );

    failing.failCommit = false;
    final resumedRevision = await store.resumePending(
      pendingRevision: pendingRevision,
      expectedRevision: legacyRevision,
    );
    expect(resumedRevision, pendingRevision);
    expect((await store.load())?.revision, pendingRevision);
    expect(await store.pendingRevision(), isNull);
  });

  test('migration readback uncertainty fails closed', () async {
    final faulty = _FaultyBackend(DraftReadbackFailure.mismatch);
    backend = faulty;
    seedLegacy(2);

    await expectLater(build().load(), throwsA(DraftReadbackFailure.mismatch));
    expect(faulty.writes, 1);
    expect(faulty.discards, 0);
  });

  Future<void> expectRefused(
    DraftStore store,
    Matcher failure, [
    TextWorkspaceDraft? draft,
    String? revision,
  ]) async {
    final original = Uint8List.fromList(backend.committed[name]!);
    await expectLater(
      store.save(
        draft ?? TextWorkspaceDraft.empty(),
        expectedRevision: revision,
      ),
      throwsA(failure),
    );
    expect(backend.committed[name], original);
    expect(backend.pending, isEmpty);
  }

  test('independent editors must refresh after an envelope changes', () async {
    final a = build(), b = build();
    final created = await a.save(sample(), expectedRevision: null);
    expect(created, sha256.convert(backend.committed[name]!).toString());
    await expectRefused(b, isA<DraftConflict>());
    final left = (await a.load())!, right = (await b.load())!;
    expect(right.revision, created);
    // Same plaintext, different nonce: the sealed bytes define the revision.
    final next = await a.save(left.draft, expectedRevision: left.revision);
    expect(next, isNot(created));
    final original = Uint8List.fromList(backend.committed[name]!);
    final edit = right.draft.copyWith(sourceText: 'edit');
    await expectLater(
      b.save(edit, expectedRevision: right.revision),
      throwsA(isA<DraftConflict>()),
    );
    expect(backend.committed[name], original);
    final refreshed = (await b.load())!;
    expect(refreshed.revision, next);
    final saved = await b.save(edit, expectedRevision: refreshed.revision);
    final reopened = (await a.load())!;
    expect(reopened.revision, saved);
    expect(reopened.draft.sourceText, 'edit');
    backend.committed.clear();
    await expectLater(
      b.save(edit, expectedRevision: saved),
      throwsA(isA<DraftConflict>()),
    );
    expect(backend.committed, isEmpty);
  });

  test('a tampered committed file fails closed', () async {
    await build().save(sample(), expectedRevision: null);
    final tampered = Uint8List.fromList(backend.committed[name]!);
    tampered[tampered.length - 1] ^= 1;
    backend.committed[name] = tampered;
    await expectLater(build().load(), throwsA(isA<DraftEnvelopeException>()));
  });

  test('a truncated committed file fails closed', () async {
    await build().save(sample(), expectedRevision: null);
    final sealed = Uint8List.fromList(backend.committed[name]!);
    backend.committed[name] = sealed.sublist(0, sealed.length - 1);
    await expectLater(build().load(), throwsA(isA<DraftEnvelopeException>()));
  });

  test(
    'replacement captures draft and uses the original key across awaits',
    () async {
      final revision = await build().save(sample(), expectedRevision: null);
      final supplied = Uint8List.fromList(key);
      final draft = _EditableDraft();
      final saving = build(supplied).save(draft, expectedRevision: revision);
      draft.edit = 'after';
      supplied[0] ^= 1;
      await saving;
      expect((await build().load())!.draft.sourceText, 'before');
    },
  );

  test('wrong key cannot replace a committed draft', () async {
    await build().save(sample(), expectedRevision: null);
    await expectRefused(
      build(Uint8List(key.length)),
      isA<DraftEnvelopeException>(),
    );
  });

  test(
    'resume authenticates both revisions and publishes only reviewed bytes',
    () async {
      final store = build();
      final first = await store.save(sample(), expectedRevision: null);
      final prior = backend.committed[name]!;
      final next = await store.save(
        sample().copyWith(sourceText: 'edited'),
        expectedRevision: first,
      );
      Future<String> resume(String? expected, {String? reviewed}) =>
          store.resumePending(
            pendingRevision: reviewed ?? next,
            expectedRevision: expected,
          );
      final conflict = throwsA(isA<DraftConflict>());
      await expectLater(resume(next), conflict);
      final staged = backend.pending[name] = backend.committed.remove(name)!;
      await expectLater(resume(first), conflict);
      expect(await resume(null), next);
      expect(backend.pending, isEmpty);
      backend.pending[name] = staged;
      backend.committed[name] = prior;
      await expectLater(resume(null), conflict);
      await expectLater(resume(next), conflict);
      await expectLater(resume(first, reviewed: first), conflict);
      for (final bytes in [prior, staged]) {
        bytes.last ^= 1;
        await expectLater(
          resume(first),
          throwsA(isA<DraftEnvelopeException>()),
        );
        bytes.last ^= 1;
      }
      expect(backend.pending[name], same(staged));
      expect(backend.committed[name], same(prior));
      expect(await resume(first), next);
      expect(backend.pending, isEmpty);
      expect((await store.load())?.draft.sourceText, 'edited');
    },
  );

  test('inspection authenticates only staging and never resolves it', () async {
    final store = build();
    final first = await store.save(sample(), expectedRevision: null);
    final prior = backend.committed[name]!;
    expect(await store.inspectPending(), isNull);
    final next = await store.save(
      sample().copyWith(sourceText: 'edited'),
      expectedRevision: first,
    );
    final staged = backend.pending[name] = backend.committed.remove(name)!;
    expect((await store.inspectPending())?.revision, next);
    expect(backend.committed, isEmpty);
    backend.committed[name] = prior;
    expect((await store.inspectPending())?.draft.sourceText, 'edited');
    staged.last ^= 1;
    await expectLater(
      store.inspectPending(),
      throwsA(isA<DraftEnvelopeException>()),
    );
    expect(backend.pending[name], same(staged));
    expect((await store.load())?.revision, first);
  });

  const sentinel = 'PRIVATE_SENTINEL';
  final valid = jsonEncode(sample().toJson());
  List<int> duplicate(String field, String spelling) => utf8.encode(
    valid.replaceFirst('"$field":', '"$spelling":"$sentinel","$field":'),
  );
  for (final entry in {
    'UTF-8': [...sentinel.codeUnits, 0xff],
    'JSON': '{"text":"$sentinel",}'.codeUnits,
    'schema': '{}'.codeUnits,
    'duplicate source': duplicate('source_text', 'source_text'),
    'duplicate translation': duplicate('text', 'text'),
    'escaped duplicate source': duplicate('source_text', r'source_\u0074ext'),
    'escaped duplicate translation': duplicate('text', r't\u0065xt'),
  }.entries) {
    test(
      'invalid ${entry.key} fails privately on load, save preflight and pending review',
      () async {
        final store = build();
        backend.committed[name] = store.envelope.seal(
          key: key,
          plaintext: Uint8List.fromList(entry.value),
        );
        final failure = isA<FormatException>()
            .having((e) => e.source, 'source', isNull)
            .having(
              (e) => e.toString(),
              'description',
              'FormatException: Invalid draft payload.',
            );
        await expectLater(store.load(), throwsA(failure));
        await expectRefused(store, failure);
        final invalid = backend.committed.remove(name)!;
        final revision = await store.save(sample(), expectedRevision: null);
        backend.pending[name] = invalid;
        final pending = (await store.pendingRevision())!;
        await expectLater(store.inspectPending(), throwsA(failure));
        await expectLater(
          store.resumePending(
            pendingRevision: pending,
            expectedRevision: revision,
          ),
          throwsA(failure),
        );
        expect(backend.pending[name], same(invalid));
        await store.discardPending(
          pendingRevision: pending,
          expectedRevision: revision,
        );
        expect((await store.load())!.revision, revision);
      },
    );
  }

  test('unreadable draft cannot be replaced', () async {
    await build().save(sample(), expectedRevision: null);
    backend.failRead = true;
    await expectRefused(
      build(),
      isA<DraftFileStoreException>().having(
        (e) => e.failure,
        'failure',
        DraftFileFailure.read,
      ),
    );
  });

  test(
    'preserve binds nonempty staging to review and committed absence',
    () async {
      final store = build();
      Future<void> preserve(String revision) =>
          store.preservePending(pendingRevision: revision);
      final conflict = throwsA(isA<DraftConflict>());
      await expectLater(preserve('missing'), conflict);
      backend.pending[name] = Uint8List(0);
      await expectLater(preserve((await store.pendingRevision())!), conflict);
      backend.pending[name] = Uint8List.fromList([1]);
      final first = (await store.pendingRevision())!;
      backend.pending[name]![0] = 2;
      await expectLater(preserve(first), conflict);
      final next = (await store.pendingRevision())!;
      await preserve(next);
      expect(await store.load(), isNull);
      backend.pending[name] = Uint8List.fromList([1]);
      await preserve(first);
      final saved = await store.save(sample(), expectedRevision: null);
      backend.pending[name] = Uint8List.fromList([3]);
      await expectLater(preserve((await store.pendingRevision())!), conflict);
      expect(backend.pending[name], [3]);
      expect((await store.load())!.revision, saved);
      expect(backend.retained[(name, first)], [1]);
      expect(backend.retained[(name, next)], [2]);
    },
  );

  test('first-save discard requires reviewed empty staging', () async {
    final store = build();
    Future<void> discard(String reviewed) =>
        store.discardPending(pendingRevision: reviewed, expectedRevision: null);
    final conflict = throwsA(isA<DraftConflict>());
    backend.pending[name] = Uint8List(0);
    final empty = (await store.pendingRevision())!;
    await expectLater(discard('stale'), conflict);
    expect(backend.pending[name], isEmpty);
    backend.pending[name] = Uint8List.fromList([1]);
    await expectLater(discard(empty), conflict);
    await expectLater(discard((await store.pendingRevision())!), conflict);
    expect(backend.pending[name], [1]);
    backend.pending[name] = Uint8List(0);
    await discard(empty);
    expect(await store.load(), isNull);
    final saved = await store.save(sample(), expectedRevision: null);
    expect((await store.load())!.revision, saved);
    backend.pending[name] = Uint8List(0);
    await expectLater(discard(empty), conflict);
    expect(backend.pending[name], isEmpty);
    expect((await store.load())!.revision, saved);
  });

  test(
    'discard binds both revisions and never removes the only draft',
    () async {
      final store = build();
      final revision = await store.save(sample(), expectedRevision: null);
      final prior = backend.committed.remove(name)!;
      backend.pending[name] = prior;
      Future<void> discard(String reviewed, {String? committed}) =>
          store.discardPending(
            pendingRevision: reviewed,
            expectedRevision: committed ?? revision,
          );
      final conflict = throwsA(isA<DraftConflict>());
      expect(
        await store.pendingRevision(),
        (await store.inspectPending())!.revision,
      );
      await expectLater(
        store.discardPending(pendingRevision: revision, expectedRevision: null),
        conflict,
      );
      await expectLater(discard(revision), conflict);
      expect(backend.pending[name], same(prior));
      backend.committed[name] = prior;
      await expectLater(discard(revision, committed: 'stale'), conflict);
      await discard(revision);
      expect(await store.pendingRevision(), isNull);
      await expectLater(discard(revision), conflict);
      backend.pending[name] = Uint8List.fromList([1, 2, 3]);
      final malformed = (await store.pendingRevision())!;
      prior.last ^= 1;
      await expectLater(
        discard(malformed),
        throwsA(isA<DraftEnvelopeException>()),
      );
      prior.last ^= 1;
      expect(await store.pendingRevision(), malformed);
      backend.pending[name] = Uint8List(0);
      await expectLater(discard(malformed), conflict);
      await discard((await store.pendingRevision())!);
      expect(backend.committed[name], same(prior));
      await store.save(sample(), expectedRevision: revision);
      final reopened = (await build().load())!.draft;
      expect(reopened.sourceLanguage, 'ja');
      expect(reopened.sourceText, '月がきれいです。🌙');
      expect(reopened.translations.map((entry) => entry.text), [
        'The moon is lovely.',
        'La lune est belle.',
      ]);
    },
  );

  for (final fault in _SealFault.values) {
    test('candidate $fault cannot overwrite a valid draft', () async {
      final store = build();
      final revision = await store.save(sample(), expectedRevision: null);
      final faulty = DraftStore(
        fileStore: store.fileStore,
        envelope: DraftEnvelopeCodec(
          aead: _FaultyAead(fault),
          nonce: _CounterNonce(),
        ),
        key: key,
      );
      await expectRefused(
        faulty,
        isA<DraftEnvelopeException>(),
        _EditableDraft(),
        revision,
      );
    });
  }

  test(
    'authenticated candidate must decode as a draft before commit',
    () async {
      final store = build();
      final revision = await store.save(sample(), expectedRevision: null);
      await expectRefused(
        store,
        isA<FormatException>(),
        _InvalidDraft(),
        revision,
      );
    },
  );

  for (final fault in DraftReadbackFailure.values) {
    test(
      'reported commit with $fault is uncertain, not retried or cleaned up',
      () async {
        final faulty = _FaultyBackend(fault);
        backend = faulty;
        await expectLater(
          build().save(sample(), expectedRevision: null),
          throwsA(fault),
        );
        expect(faulty.writes, 1);
        expect(faulty.discards, 0);

        backend = MemoryDraftBackend();
        final revision = await build().save(sample(), expectedRevision: null);
        final interrupted = _FaultyBackend(fault)
          ..pending.addAll(backend.committed);
        backend = interrupted;
        await expectLater(
          build().resumePending(
            pendingRevision: revision,
            expectedRevision: null,
          ),
          throwsA(fault),
        );
        expect(interrupted.writes, 1);
        expect(interrupted.discards, 0);
      },
    );
  }
}
