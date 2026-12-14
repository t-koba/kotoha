import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_file_store.dart';

Matcher _fails(DraftFileFailure failure) => throwsA(
  isA<DraftFileStoreException>().having((e) => e.failure, 'failure', failure),
);

void checkPosixDraftFiles(
  String platform,
  bool supported,
  Future<DraftFileBackend> Function({Directory? directory}) open,
  Future<T> Function<T>(String, DraftFileFailure, Future<T> Function()) lock,
) {
  test('refuses other platforms before resolving support', () async {
    await expectLater(open(), _fails(DraftFileFailure.unsupportedPlatform));
  }, skip: supported);

  group('$platform draft files', () {
    late DraftFileBackend backend;
    late Directory root;
    late String key, stem;
    late File pending;
    final first = Uint8List.fromList([1, 2]);
    final second = Uint8List.fromList([1, 3]);
    setUp(() async {
      root = await Directory.systemTemp.createTemp('kd-');
      addTearDown(() => root.delete(recursive: true));
      backend = await open(directory: root);
      key = backend.canonicalKey('../Draft.pending');
      stem = '${root.path}/$key';
      pending = File('$stem.pending');
    });

    test('isolates names and publishes only reviewed staging', () async {
      expect(key, matches(r'^[0-9a-f]{64}$'));
      await expectLater(
        backend.writeAndCommit('../escape', first),
        _fails(DraftFileFailure.stage),
      );
      await backend.writeAndCommit(key, first);
      await pending.writeAsBytes(second);
      final other = backend.canonicalKey('../draft.pending');
      await backend.writeAndCommit(other, first);
      expect(await backend.stagingExists(key), isTrue);
      await expectLater(
        backend.writeAndCommit(key, first),
        _fails(DraftFileFailure.savePending),
      );
      await expectLater(
        backend.commitStaging(key, first),
        _fails(DraftFileFailure.commit),
      );
      expect(await backend.readStaging(key), second);
      expect(await backend.readCommitted(key), first);
      await backend.commitStaging(key, second);
      expect(await backend.readStaging(key), isNull);
      expect(await backend.readCommitted(key), second);
      expect(await backend.readCommitted(other), first);
    });

    test(
      'discard compares all bytes, distinguishing empty and absent',
      () async {
        await pending.create();
        await backend.discardStaging(key, expected: Uint8List(0));
        await expectLater(
          backend.discardStaging(key, expected: Uint8List(0)),
          _fails(DraftFileFailure.discard),
        );
        await pending.writeAsBytes(second);
        await expectLater(
          backend.discardStaging(key, expected: first),
          _fails(DraftFileFailure.discard),
        );
        expect(await pending.readAsBytes(), second);
        await backend.discardStaging(key);
        await backend.discardStaging(key);
        expect(await backend.stagingExists(key), isFalse);
      },
    );

    test(
      'preserve requires nonempty staging and never replaces recovery',
      () async {
        final failure = _fails(DraftFileFailure.preserve);
        await pending.create();
        await expectLater(backend.preserveStaging(key, Uint8List(0)), failure);
        await pending.writeAsBytes(first);
        await backend.preserveStaging(key, first);
        expect(await pending.exists(), isFalse);
        final recovery = File('$stem.${sha256.convert(first)}.recovery');
        expect(await recovery.readAsBytes(), first);
        await recovery.writeAsBytes(second);
        await pending.writeAsBytes(first);
        await expectLater(backend.preserveStaging(key, first), failure);
        expect(await recovery.readAsBytes(), second);
        await recovery.delete();
        await File('$stem.draft').writeAsBytes(second);
        await expectLater(backend.preserveStaging(key, first), failure);
        expect(await pending.readAsBytes(), first);
      },
    );

    test('refuses linked or non-regular staging', () async {
      final target = File('$stem.target');
      await target.writeAsBytes(first);
      final link = await Link(pending.path).create(target.path);
      await expectLater(
        backend.readStaging(key),
        _fails(DraftFileFailure.read),
      );
      await expectLater(
        backend.commitStaging(key, first),
        _fails(DraftFileFailure.commit),
      );
      await link.delete();
      await Directory(pending.path).create();
      await expectLater(
        backend.discardStaging(key),
        _fails(DraftFileFailure.discard),
      );
      expect(await target.readAsBytes(), first);
    });

    test(
      'other handles refuse live staging even in the same isolate',
      () async {
        final peer = await open(directory: root);
        await pending.writeAsBytes(first);
        await lock('$stem.lock', DraftFileFailure.stage, () async {
          final busy = _fails(DraftFileFailure.savePending);
          await expectLater(peer.readStaging(key), busy);
          await expectLater(peer.discardStaging(key), busy);
        });
        expect(await peer.readStaging(key), first);
      },
    );
  }, skip: !supported);
}
