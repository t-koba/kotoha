import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/portable_backup_preflight.dart';
import 'package:kotoha/workspace.dart';
import 'package:kotoha/workspace_backup.dart';
import 'package:sodium/sodium_sumo.dart';

import 'support/hex_bytes.dart';

// Public fixture data only. See design/sqlcipher_audit.md.
const profile = (id: 'fixture', passes: 2, memoryBytes: 1048576);
const policy = (
  profile: profile,
  maxPasswordBytes: 12,
  maxAssociatedDataBytes: 300,
  maxCombinedBytes: 42,
);
const phrase = ' 月e\u0301🌙 '; // 12 UTF-8 bytes, including both spaces.

final message = utf8.encode('こんにちは\nمرحبا');

Future<T> _withFixturePassword<T extends Object>(
  SodiumSumo sodium,
  FutureOr<T?> Function(Uint8List) use,
) async => (await withRecoveryPassphrase<T?>(
  sodium,
  local: policy,
  passphrase: phrase,
  use: use,
))!;

Future<OpenedManifest> _restoreFixtureInWorker() async =>
    _restoreFixture(await SodiumSumoInit.init());

Future<ManifestBackupCandidate> _sealFixtureInWorker() async {
  final sodium = await SodiumSumoInit.init();
  return _withFixturePassword<ManifestBackupCandidate>(
    sodium,
    (password) => sealManifestBackupCandidate(
      sodium,
      local: policy,
      supportedCapabilities: 3,
      requiredCapabilities: 2,
      password: password,
      plaintext: message,
    ),
  );
}

Future<OpenedManifest> _restoreFixture(SodiumSumo sodium) async {
  final envelope = hexBytes(
    '4b4f544f48412d4241434b555001000000020766697874757265'
    '00000002001000000000002a'
    '000102030405060708090a0b0c0d0e0f'
    '101112131415161718191a1b1c1d1e1f2021222324252627'
    'd9bbd7555370f7405a285bbda193a2410926d4c9df2168f06c60'
    'e8fd0caf996cb1474496cb54bd67223a',
  );
  return _withFixturePassword<OpenedManifest>(
    sodium,
    (password) => openManifestBackupEnvelope(
      sodium,
      local: policy,
      supportedCapabilities: 3,
      password: password,
      envelope: Stream.value(envelope),
    ),
  );
}

void main() {
  late SodiumSumo sodium;
  setUpAll(() async {
    sodium = await SodiumSumoInit.init();
  });

  test('Argon2id v1.3 matches pwhash_argon2id tv[6]', () {
    final password = hexBytes(
      'b540beb016a5366524d4605156493f9874514a5aa58818cd0c6dfffaa9e90205f17b',
    );
    final expected = hexBytes(
      '7fb72409b0987f8190c3729710e98c3f80c5a8727d425fdcde7f3644d467fe97'
      '3f5b5fee683bd3fce812cb9ae5e9921a2d06c2f1905e4e839692f2b934b682f1'
      '1a2fe2b90482ea5dd234863516dba6f52dc0702d324ec77d860c2e181f84472b'
      'd7104fedce071ffa93c5309494ad51623d214447a7b2b1462dc7d5d55a1f6fd5'
      'b54ce024118d86f0c6489d16545aaa87b6689dad9f2fb47fda9894f8e12b87d9'
      '78b483ccd4cc5fd9595cdc7a818452f915ce2f7df95ec12b1c72e3788d473441'
      'd884f9748eb14703c21b45d82fd667b85f5b2d98c13303b3fe76285531a826b6'
      'fc0fe8e3dddecf',
    );
    final derived = sodium.crypto.pwhash(
      outLen: 231,
      password: Int8List.sublistView(password),
      // crypto_pwhash consumes only the first 16 bytes of the fixture salt.
      salt: hexBytes('44071f6d181561670bda728d43fb79b4'),
      opsLimit: 1,
      memLimit: 1631659,
      alg: CryptoPwhashAlgorithm.argon2id13,
    );
    try {
      derived.runUnlockedSync((bytes) => expect(bytes, expected));
    } finally {
      derived.dispose();
    }
  });

  test('XChaCha20-Poly1305 IETF matches first combined vector with AD', () {
    final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
    final message = ascii.encode(
      "Ladies and Gentlemen of the class of '99: If I could offer you "
      'only one tip for the future, sunscreen would be it.',
    );
    final nonce = hexBytes('07000000404142434445464748494a4b4c4d4e4f50515253');
    final ad = hexBytes('50515253c0c1c2c3c4c5c6c7');
    final expected = hexBytes(
      'f8ebea4875044066fc162a0604e171feecfb3d20425248563bcfd5a155dcc47b'
      'bda70b86e5ab9b55002bd1274c02db35321acd7af8b2e2d25015e136b7679458'
      'e9f43243bf719d639badb5feac03f80a19a96ef10cb1d15333a837b90946ba38'
      '54ee74da3f2585efc7e1e170e17e15e563e77601f4f85cafa8e5877614e143e6'
      '8420',
    );
    final key = sodium.secureCopy(
      hexBytes(
        '808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f',
      ),
    );
    try {
      Uint8List decrypt(Uint8List combined, Uint8List data) => aead.decrypt(
        cipherText: combined,
        nonce: nonce,
        key: key,
        additionalData: data,
      );
      expect(
        aead.encrypt(
          message: message,
          nonce: nonce,
          key: key,
          additionalData: ad,
        ),
        expected,
      );
      expect(decrypt(expected, ad), message);
      final rejected = throwsA(isA<SodiumException>());
      expect(
        () => decrypt(expected, Uint8List.fromList(ad)..[0] ^= 1),
        rejected,
      );
      for (final index in [0, expected.length - 1]) {
        final changed = Uint8List.fromList(expected)..[index] ^= 1;
        expect(() => decrypt(changed, ad), rejected);
      }
    } finally {
      key.dispose();
    }
  });

  const limits = (
    profile: profile,
    maxPasswordBytes: 12,
    maxAssociatedDataBytes: 7,
    maxCombinedBytes: 42,
  );

  final recovery = ascii.encode('fixture');
  final payload = ascii.encode('abc');
  ManifestBackupCandidate? sealManifest({
    BackupLimits? local = policy,
    int bits = 1,
    int mask = 3,
    Uint8List? password,
  }) => sealManifestBackupCandidate(
    sodium,
    local: local,
    supportedCapabilities: mask,
    requiredCapabilities: bits,
    password: password ?? recovery,
    plaintext: payload,
  );

  test(
    'manifest pins encoding and authenticates even supported bit changes',
    () {
      final candidate = sealManifest()!;
      expect(
        candidate.header,
        hexBytes(
          '4b4f544f48412d4241434b5550'
          '01'
          '00000001'
          '07'
          '66697874757265'
          '00000002'
          '00100000'
          '00000013',
        ),
      );
      final result = openManifestBackupCandidate(
        sodium,
        local: policy,
        supportedCapabilities: 3,
        password: recovery,
        candidate: candidate,
      )!;
      expect(result.requiredCapabilities, 1);
      expect(result.plaintext, payload);
      final other = sealManifest(bits: 2)!;
      expect(
        openManifestBackupCandidate(
          sodium,
          local: policy,
          supportedCapabilities: 3,
          password: recovery,
          candidate: (header: other.header, sealed: candidate.sealed),
        ),
        isNull,
      );
    },
  );

  test(
    'manifest rejects missing or unrepresentable policy and empty recovery',
    () {
      final candidate = sealManifest()!;
      void rejects(BackupLimits? local, {int mask = 3, Uint8List? password}) {
        expect(
          sealManifest(local: local, mask: mask, password: password),
          isNull,
        );
        expect(
          openManifestBackupCandidate(
            sodium,
            local: local,
            supportedCapabilities: mask,
            password: password ?? recovery,
            candidate: candidate,
          ),
          isNull,
        );
      }

      rejects(null);
      rejects(limits); // AD cap below header size
      rejects(policy, password: Uint8List(0));
      for (final mask in [-1, 2, 0x100000001]) {
        rejects(policy, mask: mask);
      }
      expect(sealManifest(bits: 0x100000001), isNull);
      for (final id in ['', 'é', 'x\n', 'a' * 256]) {
        rejects((
          profile: (id: id, passes: 2, memoryBytes: 1048576),
          maxPasswordBytes: 12,
          maxAssociatedDataBytes: 300,
          maxCombinedBytes: 42,
        ));
      }
    },
  );

  test('even authentic noncanonical or mismatched headers are rejected', () {
    final valid = sealManifest()!.header;
    for (final header in [
      valid.sublist(0, 10),
      valid.sublist(0, valid.length - 1),
      Uint8List.fromList([...valid, 0]),
      // Magic, version, ID length, case, passes, memory and combined length.
      for (final index in [0, 13, 18, 19, 29, 33, 37])
        Uint8List.fromList(valid)..[index] ^= 0x20,
    ]) {
      final sealed = sealPortableBackupCandidate(
        sodium,
        local: policy,
        password: recovery,
        associatedData: header,
        plaintext: payload,
      )!;
      expect(
        openManifestBackupCandidate(
          sodium,
          local: policy,
          supportedCapabilities: 3,
          password: recovery,
          candidate: (header: header, sealed: sealed),
        ),
        isNull,
      );
    }
  });

  Future<OpenedManifest?> readManifest(
    ManifestBackupCandidate candidate,
    Stream<List<int>> source, {
    BackupLimits? local = policy,
    int mask = 3,
    Uint8List? password,
    int? length,
  }) => openManifestBackupStream(
    sodium,
    local: local,
    supportedCapabilities: mask,
    password: password ?? recovery,
    header: candidate.header,
    salt: candidate.sealed.salt,
    nonce: candidate.sealed.nonce,
    combinedBytes: length ?? candidate.sealed.combined.length,
    combined: source,
  );

  test('manifest rejects invalid declarations without listening', () async {
    final candidate = sealManifest()!;
    var listened = false;
    Stream<List<int>> source() async* {
      listened = true;
      yield candidate.sealed.combined;
    }

    expect(await readManifest(candidate, source(), local: null), isNull);
    expect(
      await readManifest(candidate, source(), password: Uint8List(0)),
      isNull,
    );
    expect(await readManifest(candidate, source(), mask: 2), isNull);
    expect(await readManifest(candidate, source(), local: limits), isNull);
    expect(await readManifest(candidate, source(), length: 18), isNull);
    candidate.header[0] ^= 1;
    expect(await readManifest(candidate, source()), isNull);
    expect(listened, isFalse);
  });

  test(
    'manifest authenticates the snapshot taken before subscription',
    () async {
      final candidate = sealManifest()!;
      final other = sealManifest(bits: 2)!;
      final bytes = candidate.sealed.combined;
      final source = StreamController<List<int>>(
        onListen: () => candidate.header.setAll(0, other.header),
      );
      source.add(bytes.sublist(0, 1));
      source.add(bytes.sublist(1));
      final result = readManifest(candidate, source.stream);
      await source.close();
      final opened = (await result)!;
      expect(opened.requiredCapabilities, 1);
      expect(opened.plaintext, payload);
    },
  );

  test('manifest stream rejects truncation and tampering', () async {
    final candidate = sealManifest()!;
    final bytes = candidate.sealed.combined;
    expect(
      await readManifest(candidate, Stream.value(bytes.sublist(1))),
      isNull,
    );
    expect(
      await readManifest(
        candidate,
        Stream.value(Uint8List.fromList(bytes)..[0] ^= 1),
      ),
      isNull,
    );
    candidate.header.setAll(0, sealManifest(bits: 2)!.header);
    expect(await readManifest(candidate, Stream.value(bytes)), isNull);
  });

  test(
    'recovery preserves exact UTF-8 through completion then clears it',
    () async {
      late Uint8List borrowed;
      final result = await withRecoveryPassphrase(
        sodium,
        local: policy,
        passphrase: phrase,
        use: (bytes) async {
          borrowed = bytes;
          await Future<void>.delayed(Duration.zero);
          expect(bytes, hexBytes('20e69c8865cc81f09f8c9920'));
          return true;
        },
      );
      expect(result, isTrue);
      expect(borrowed, Uint8List(12));
    },
  );

  test('recovery matches SDK UTF-8 at scalar boundaries', () async {
    for (final text in [
      '\x00\x7f\u0080\u07ff\u0800\ud7ff',
      '\ue000\uffff\u{10000}',
      '\u{10ffff}',
    ]) {
      final accepted = await withRecoveryPassphrase(
        sodium,
        local: policy,
        passphrase: text,
        use: (bytes) {
          expect(bytes, utf8.encode(text));
          return true;
        },
      );
      expect(accepted, isTrue);
    }
  });

  test('invalid recovery input never reaches the operation', () async {
    Future<void> reject(String text, {BackupLimits? local = policy}) async {
      expect(
        await withRecoveryPassphrase<bool>(
          sodium,
          local: local,
          passphrase: text,
          use: (_) => fail('rejected input reached operation'),
        ),
        isNull,
      );
    }

    await reject(phrase, local: null);
    for (final text in [
      '',
      '1234567890123',
      '${phrase}a',
      'a\ud800',
      '\udc00b',
      '\ud800b',
    ]) {
      await reject(text);
    }
  });

  test('recovery clears borrowed bytes even on asynchronous failure', () async {
    late Uint8List borrowed;
    final error = StateError('fixture');
    await expectLater(
      withRecoveryPassphrase<void>(
        sodium,
        local: policy,
        passphrase: '\ufffd',
        use: (bytes) async {
          borrowed = bytes;
          await Future<void>.delayed(Duration.zero);
          throw error;
        },
      ),
      throwsA(same(error)),
    );
    expect(borrowed, Uint8List(3));
  });

  Stream<Uint8List>? writeEnvelope({
    BackupLimits? local = policy,
    int bits = 1,
    Uint8List? plaintext,
    Uint8List? password,
  }) => sealManifestBackupEnvelope(
    sodium,
    local: local,
    supportedCapabilities: 3,
    requiredCapabilities: bits,
    password: password ?? recovery,
    plaintext: plaintext ?? payload,
  );

  Future<OpenedManifest?> readEnvelope(
    Stream<List<int>> input, {
    BackupLimits? local = policy,
    int mask = 3,
    Uint8List? password,
  }) => openManifestBackupEnvelope(
    sodium,
    local: local,
    supportedCapabilities: mask,
    password: password ?? recovery,
    envelope: input,
  );

  void checkFixture(OpenedManifest opened) {
    final plaintext = opened.plaintext;
    try {
      expect(opened.requiredCapabilities, 2);
      expect(plaintext, message);
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  test('restores an independently packed public envelope', () async {
    checkFixture(await _restoreFixture(sodium));
  });

  test(
    'returns authenticated fixture bytes from worker-local sodium',
    () async {
      checkFixture(await Isolate.run(_restoreFixtureInWorker));
    },
  );

  test('opens a candidate sealed with worker-local sodium', () async {
    final candidate = await Isolate.run(_sealFixtureInWorker);
    final opened = await _withFixturePassword<OpenedManifest>(
      sodium,
      (password) => openManifestBackupCandidate(
        sodium,
        local: policy,
        supportedCapabilities: 3,
        password: password,
        candidate: candidate,
      ),
    );
    checkFixture(opened);
  });

  group('experimental workspace envelope', () {
    const workspaceBit = 1;
    const local = (
      profile: profile,
      maxPasswordBytes: 12,
      maxAssociatedDataBytes: 300,
      maxCombinedBytes: 1024,
    );
    final draft = TextWorkspaceDraft(
      sourceLanguage: '日本語',
      sourceText: 'こんにちは🌏',
      translations: const [
        ManualTranslationDraft(
          targetLanguage: 'العربية',
          text: 'مرحبا',
          needsReview: false,
        ),
        ManualTranslationDraft(
          targetLanguage: 'Français',
          text: 'Salut',
          needsReview: true,
        ),
      ],
    );

    Future<Stream<Uint8List>?> seal({
      BackupLimits? limits = local,
      int bits = workspaceBit,
    }) => sealWorkspaceBackupEnvelope(
      sodium,
      local: limits,
      workspaceCapabilities: bits,
      passphrase: phrase,
      draft: draft,
    );

    Future<ManifestBackupCandidate> collect(Stream<Uint8List> envelope) async =>
        (await collectManifestBackupEnvelope(
          sodium,
          local: local,
          supportedCapabilities: 3,
          envelope: envelope,
        ))!;

    Future<TextWorkspaceDraft?> restore(
      ManifestBackupCandidate candidate, {
      BackupLimits? limits = local,
      int bits = workspaceBit,
      String text = phrase,
    }) => restoreWorkspaceBackupCandidate(
      sodium,
      local: limits,
      workspaceCapabilities: bits,
      passphrase: text,
      candidate: candidate,
    );

    Future<ManifestBackupCandidate> authenticated(
      String data, {
      int bits = workspaceBit,
    }) async {
      final envelope = await _withFixturePassword<Stream<Uint8List>>(sodium, (
        password,
      ) {
        final bytes = utf8.encode(data);
        try {
          return writeEnvelope(
            local: local,
            bits: bits,
            plaintext: bytes,
            password: password,
          );
        } finally {
          bytes.fillRange(0, bytes.length, 0);
        }
      });
      return collect(envelope);
    }

    Future<void> checkDraft(ManifestBackupCandidate candidate) async {
      final opened = (await restore(candidate))!;
      expect(opened.sourceLanguage, draft.sourceLanguage);
      expect(opened.sourceText, draft.sourceText);
      (String, String, bool) fields(ManualTranslationDraft t) =>
          (t.targetLanguage, t.text, t.needsReview);
      expect(opened.translations.map(fields), draft.translations.map(fields));
    }

    test('restores independently packed multilingual workspace', () async {
      final bytes = base64Decode(
        'S09UT0hBLUJBQ0tVUAEAAAABB2ZpeHR1cmUAAAACABAAAAAAAQgoKSorLC0uLzAxMjM0'
        'NTY3ODk6Ozw9Pj9AQUJDREVGR0hJSktMTU5PABrqUXKcsDnqjfggdhPAltKo3CQuHEVX'
        'AEJyEMlDgzbVvdBW07jem7Tn121hzkYKhOBXqGiXso4+MYYlKzEiBVZ6qBdlfq27mMjV'
        'ddtRhI26iAtuPWOsKgTVgNcdK30Epz1Z2/VeW/C2XE8SYd68PKPfiUPi2MUUJQCsNdqV'
        '75EQuGP+Yp8PMVdgdulfFPGvouz8UI54rsU5pPSu7d0+vCTztmQoDvQyCOvoK3LDc8yH'
        '9cYWwvTxMRnnvN+3QsCvTD81p15vQU3ax/veI2xE/n0ZhuRYV/Wl5ypa68+/FWCQW/wv'
        'C0eNFAxWZliDgFh9HGG1y9O1ktnIq4RI8CXuyQkvTEaBrh+I',
      );
      await checkDraft(await collect(Stream.value(bytes)));
    });

    test('round-trips and rejects changed recovery or ciphertext', () async {
      final candidate = await collect((await seal())!);
      await checkDraft(candidate);
      expect(await restore(candidate, text: phrase.trim()), isNull);
      candidate.sealed.combined[0] ^= 1;
      expect(await restore(candidate), isNull);
    });

    test('requires trusted limits and a nonzero uint32 identity', () async {
      final candidate = await collect((await seal())!);
      expect(await seal(limits: null), isNull);
      expect(await restore(candidate, limits: null), isNull);
      for (final bits in [-1, 0, 0x100000000]) {
        expect(await seal(bits: bits), isNull);
        expect(await restore(candidate, bits: bits), isNull);
      }
    });

    test(
      'checks manifest policy and reserves tag space before encoding',
      () async {
        BackupLimits limit(
          int size, {
          BackupProfile cost = profile,
          int ad = 300,
        }) => (
          profile: cost,
          maxPasswordBytes: local.maxPasswordBytes,
          maxAssociatedDataBytes: ad,
          maxCombinedBytes: size,
        );
        final tag = sodium.crypto.aeadXChaCha20Poly1305IETF.aBytes;
        final size = utf8.encode(jsonEncode(draft.toJson())).length + tag;
        expect(
          manifestPayloadCapacity(sodium, limit(0x100000000), workspaceBit),
          0xffffffff - tag,
        );
        // One byte of capacity would throw if the encoder ran.
        final tiny = tag + 1;
        await expectLater(seal(limits: limit(tiny)), throwsFormatException);
        for (final invalid in [
          limit(tiny, cost: (id: 'bad id', passes: 2, memoryBytes: 1048576)),
          limit(tiny, cost: (id: 'fixture', passes: 0, memoryBytes: 1048576)),
          limit(
            tiny,
            cost: (id: 'fixture', passes: 2, memoryBytes: 0x100000000),
          ),
          limit(tiny, ad: 1),
        ]) {
          expect(await seal(limits: invalid), isNull);
        }
        expect(await seal(limits: limit(-0x8000000000000000)), isNull);
        expect(await seal(limits: limit(tag)), isNull);
        await expectLater(seal(limits: limit(size - 1)), throwsFormatException);
        expect(await seal(limits: limit(size)), isNotNull);
      },
    );

    test('requires exact authenticated identity before parsing', () async {
      for (final bits in [0, 2, 3]) {
        expect(
          await restore(await authenticated('not JSON', bits: bits)),
          isNull,
        );
      }
      expect(await restore(await authenticated('not JSON'), bits: 3), isNull);
    });

    test(
      'rejects authenticated duplicate members and unknown versions',
      () async {
        final fields = draft.toJson();
        for (final invalid in [
          jsonEncode(fields).replaceFirst('{', '{"source_text":"duplicate",'),
          jsonEncode({
            ...fields,
            'format_version': TextWorkspaceDraft.currentFormatVersion + 1,
          }),
        ]) {
          await expectLater(
            restore(await authenticated(invalid)),
            throwsA(
              isA<FormatException>()
                  .having((e) => e.source, 'source', isNull)
                  .having(
                    (e) => e.message,
                    'message',
                    'Invalid draft payload.',
                  ),
            ),
          );
        }
      },
    );
  });

  test('collection checks framing but only opening authenticates', () async {
    final fields = await writeEnvelope()!.toList();
    Future<ManifestBackupCandidate?> collect(List<Uint8List> chunks) =>
        collectManifestBackupEnvelope(
          sodium,
          local: policy,
          supportedCapabilities: 3,
          envelope: Stream.fromIterable(chunks),
        );
    expect(await collect(fields.sublist(0, 3)), isNull);
    expect(await collect([...fields, Uint8List(1)]), isNull);
    fields.last[0] ^= 1;
    final candidate = (await collect(fields))!;
    fields.last[0] ^= 1;
    OpenedManifest? open(int mask) => openManifestBackupCandidate(
      sodium,
      local: policy,
      supportedCapabilities: mask,
      password: recovery,
      candidate: candidate,
    );
    expect(open(3), isNull);
    candidate.sealed.combined[0] ^= 1;
    expect(open(2), isNull);
    expect(open(3)?.plaintext, payload);
  });

  test('envelope survives every split and dense empty chunks', () async {
    final fields = await writeEnvelope()!.toList();
    expect(fields.map((field) => field.length), [38, 16, 24, 19]);
    final bytes = Uint8List.fromList(fields.expand((field) => field).toList());
    Future<void> check(Stream<List<int>> stream) async {
      final result = (await readEnvelope(stream))!;
      expect(result.requiredCapabilities, 1);
      expect(result.plaintext, payload);
    }

    for (var i = 0; i <= bytes.length; i++) {
      await check(Stream.fromIterable([bytes.sublist(0, i), bytes.sublist(i)]));
    }
    await check(
      Stream.fromIterable([
        for (final byte in bytes) ...[
          <int>[],
          [byte],
        ],
      ]),
    );
    final password = Uint8List.fromList(recovery);
    final source = StreamController<List<int>>(onListen: () => password[0] ^= 1)
      ..add(bytes);
    final result = readEnvelope(source.stream, password: password);
    await source.close();
    expect((await result)?.plaintext, payload);
  });

  test(
    'envelope requires policy, exact framing and authenticated fields',
    () async {
      expect(writeEnvelope(local: null), isNull);
      final fields = await writeEnvelope()!.toList();
      final bytes = fields.expand((field) => field).toList();
      var listened = false;
      Stream<List<int>> source() async* {
        listened = true;
        yield bytes;
      }

      for (final local in [null, limits]) {
        expect(await readEnvelope(source(), local: local), isNull);
      }
      for (final size in [0, policy.maxPasswordBytes + 1]) {
        expect(await readEnvelope(source(), password: Uint8List(size)), isNull);
      }
      expect(listened, isFalse);
      expect(await readEnvelope(source(), mask: 2), isNull);
      expect(await readEnvelope(source(), password: payload), isNull);
      for (final i in [0, 17, 18, 37, 38, 54, 78, bytes.length - 1]) {
        expect(await readEnvelope(Stream.value(bytes.sublist(0, i))), isNull);
        expect(
          await readEnvelope(Stream.value(bytes.toList()..[i] ^= 1)),
          isNull,
        );
        expect(
          await readEnvelope(Stream.value(bytes.toList()..[i] += 256)),
          isNull,
        );
      }
      expect(await readEnvelope(Stream.value([...bytes, 0])), isNull);
    },
  );

  test(
    'envelope cancels on bad header, excess or error at any boundary',
    () async {
      final fields = await writeEnvelope()!.toList();
      final header = fields.first;
      Future<void> rejected(
        List<List<int>> chunks, {
        bool error = false,
      }) async {
        var cancelled = false;
        final source = StreamController<List<int>>(
          onCancel: () => cancelled = true,
        );
        for (final chunk in chunks) {
          source.add(chunk);
        }
        if (error) {
          source.addError(StateError('source detail'));
          for (final field in fields.skip(chunks.length)) {
            source.add(field);
          }
        }
        expect(await readEnvelope(source.stream), isNull);
        expect(cancelled, isTrue);
        await source.close();
      }

      for (var i = 0; i <= fields.length; i++) {
        await rejected(fields.take(i).toList(), error: true);
      }
      await rejected([header.toList()..[0] ^= 1]);
      for (final length in [15, 43]) {
        await rejected([header.toList()..last = length]);
      }
      await rejected([
        ...fields,
        [0],
      ]);
    },
  );

  test('preflight requires exact local costs and bounded byte counts', () {
    bool accepts({
      BackupLimits? local = limits,
      BackupProfile requested = profile,
      int password = 12,
      int salt = 16,
      int nonce = 24,
      int ad = 7,
      int combined = 42,
    }) => admitsPortableBackup(
      sodium,
      local: local,
      requested: requested,
      passwordBytes: password,
      saltBytes: salt,
      nonceBytes: nonce,
      associatedDataBytes: ad,
      combinedBytes: combined,
    );

    bool matching(int passes, int memoryBytes) {
      final cost = (id: profile.id, passes: passes, memoryBytes: memoryBytes);
      return accepts(
        local: (
          profile: cost,
          maxPasswordBytes: limits.maxPasswordBytes,
          maxAssociatedDataBytes: limits.maxAssociatedDataBytes,
          maxCombinedBytes: limits.maxCombinedBytes,
        ),
        requested: cost,
      );
    }

    final kdf = sodium.crypto.pwhash;
    for (final (ops, mem, outside) in [
      (kdf.opsLimitMin, kdf.memLimitMin, -1),
      (kdf.opsLimitMax, kdf.memLimitMax, 1),
    ]) {
      expect(matching(ops, profile.memoryBytes), isTrue);
      expect(matching(ops + outside, profile.memoryBytes), isFalse);
      expect(matching(profile.passes, mem), isTrue);
      expect(matching(profile.passes, mem + outside), isFalse);
    }

    expect(accepts(), isTrue);
    expect(accepts(ad: 0, combined: 16), isTrue);
    expect(accepts(local: null), isFalse);
    expect(
      accepts(requested: (id: 'other', passes: 2, memoryBytes: 1048576)),
      isFalse,
    );
    for (final delta in [-1, 1]) {
      expect(
        accepts(
          requested: (id: 'fixture', passes: 2 + delta, memoryBytes: 1048576),
        ),
        isFalse,
      );
      expect(
        accepts(
          requested: (id: 'fixture', passes: 2, memoryBytes: 1048576 + delta),
        ),
        isFalse,
      );
      expect(accepts(salt: 16 + delta), isFalse);
      expect(accepts(nonce: 24 + delta), isFalse);
    }
    expect(accepts(password: -1), isFalse);
    expect(accepts(password: 13), isFalse);
    expect(accepts(ad: -1), isFalse);
    expect(accepts(ad: 8), isFalse);
    expect(accepts(combined: 15), isFalse);
    expect(accepts(combined: 43), isFalse);
  });

  final nonce = hexBytes('101112131415161718191a1b1c1d1e1f2021222324252627');
  final ad = ascii.encode('fixture');
  final expected = hexBytes(
    'bc2e21c0c190caea850e94a2a6ad725b8fe512ddee814e37644901dbbd78b2d0'
    '71fa55b3c4e1fec0921e',
  );
  final salt = hexBytes('000102030405060708090a0b0c0d0e0f');
  final password = utf8.encode('月 e\u0301 🌙');

  SealedBackupCandidate? seal({
    BackupLimits? local = limits,
    Uint8List? recovery,
    Uint8List? data,
    Uint8List? plaintext,
  }) => sealPortableBackupCandidate(
    sodium,
    local: local,
    password: recovery ?? password,
    associatedData: data ?? ad,
    plaintext: plaintext ?? message,
  );

  test('sealing refreshes salt and nonce and opens at both size bounds', () {
    final first = seal()!;
    final second = seal()!;
    expect(second.salt, isNot(equals(first.salt)));
    expect(second.nonce, isNot(equals(first.nonce)));
    final empty = Uint8List(0);
    for (final (candidate, input, data) in [
      (first, message, ad),
      (second, message, ad),
      (seal(plaintext: empty, data: empty)!, empty, empty),
    ]) {
      expect(candidate.combined, hasLength(input.length + 16));
      expect(
        openPortableBackupCandidate(
          sodium,
          local: limits,
          requested: profile,
          password: password,
          salt: candidate.salt,
          nonce: candidate.nonce,
          associatedData: data,
          combined: candidate.combined,
        ),
        input,
      );
    }
  });

  test('sealing requires policy, recovery bytes and room for the tag', () {
    expect(seal(local: null), isNull);
    expect(seal(recovery: Uint8List(0)), isNull);
    expect(seal(recovery: Uint8List(13)), isNull);
    expect(seal(data: Uint8List(8)), isNull);
    expect(seal(plaintext: Uint8List(27)), isNull);
  });

  test('Argon2id key authenticates exact UTF-8 input with XChaCha20', () {
    final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
    final key = sodium.crypto.pwhash(
      outLen: aead.keyBytes,
      password: Int8List.sublistView(password),
      salt: salt,
      opsLimit: profile.passes,
      memLimit: profile.memoryBytes,
      alg: CryptoPwhashAlgorithm.argon2id13,
    );
    try {
      expect(
        aead.encrypt(
          message: message,
          nonce: nonce,
          key: key,
          additionalData: ad,
        ),
        expected,
      );
    } finally {
      key.dispose();
    }

    Uint8List? open({
      BackupLimits? local = limits,
      Uint8List? recovery,
      Uint8List? inputSalt,
      Uint8List? inputNonce,
      Uint8List? data,
      Uint8List? combined,
    }) => openPortableBackupCandidate(
      sodium,
      local: local,
      requested: profile,
      password: recovery ?? password,
      salt: inputSalt ?? salt,
      nonce: inputNonce ?? nonce,
      associatedData: data ?? ad,
      combined: combined ?? expected,
    );

    Uint8List changed(Uint8List bytes, [int index = 0]) =>
        Uint8List.fromList(bytes)..[index] ^= 1;

    expect(open(), message);
    expect(open(local: null), isNull);
    // The authentic input is one byte too large under this policy.
    expect(
      open(
        local: (
          profile: profile,
          maxPasswordBytes: limits.maxPasswordBytes,
          maxAssociatedDataBytes: limits.maxAssociatedDataBytes,
          maxCombinedBytes: expected.length - 1,
        ),
      ),
      isNull,
    );
    expect(open(inputSalt: changed(salt)), isNull);
    expect(open(inputNonce: changed(nonce)), isNull);
    expect(open(data: changed(ad)), isNull);
    expect(open(combined: changed(expected)), isNull);
    expect(open(combined: changed(expected, expected.length - 1)), isNull);
    expect(open(recovery: utf8.encode('月 é 🌙')), isNull);
  });

  Future<Uint8List?> read(
    Stream<List<int>> source, {
    int length = 42,
    Uint8List? data,
  }) => openPortableBackupStream(
    sodium,
    local: limits,
    requested: profile,
    password: password,
    salt: salt,
    nonce: nonce,
    associatedData: data ?? ad,
    combinedBytes: length,
    combined: source,
  );

  test('stream rejects invalid declarations before listening', () async {
    final source = StreamController<List<int>>();
    expect(await read(source.stream, length: 15), isNull);
    expect(await read(source.stream, length: 43), isNull);
    expect(await read(source.stream, data: Uint8List(8)), isNull);
    expect(source.hasListener, isFalse);
    unawaited(source.close());
  });

  test('stream snapshots parameters and copies chunks before reuse', () async {
    final inputs = [password, salt, nonce, ad].map(Uint8List.fromList).toList();
    Stream<List<int>> chunks() async* {
      final chunk = expected.sublist(0, 21);
      yield chunk;
      chunk.setRange(0, 21, expected, 21);
      yield [];
      yield chunk;
    }

    final result = openPortableBackupStream(
      sodium,
      local: limits,
      requested: profile,
      password: inputs[0],
      salt: inputs[1],
      nonce: inputs[2],
      associatedData: inputs[3],
      combinedBytes: expected.length,
      combined: chunks(),
    );
    for (final bytes in inputs) {
      bytes[0] ^= 1;
    }
    expect(await result, message);
  });

  test('stream requires exact authenticated bytes and clean EOF', () async {
    for (final data in [
      expected.sublist(1),
      Uint8List.fromList(expected)..last ^= 1,
      [expected.first + 256, ...expected.skip(1)],
    ]) {
      expect(await read(Stream.value(data)), isNull);
    }
    for (final extra in [true, false]) {
      var cancelled = false;
      final source = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      )..add(expected);
      if (extra) {
        source.add([0]);
      } else {
        source.addError(StateError('source detail'));
      }
      expect(await read(source.stream), isNull);
      expect(cancelled, isTrue);
      await source.close();
    }
    expect(await read(Stream.value(expected.toList())), message);
  });
}
