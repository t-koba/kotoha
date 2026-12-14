import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/apple_draft_file_backend.dart';
import 'package:kotoha/apple_draft_store.dart';
import 'package:kotoha/draft_file_store.dart';
import 'package:kotoha/draft_store.dart';
import 'package:kotoha/protected_key_store.dart';
import 'package:kotoha/workspace.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final apple = Platform.isMacOS || Platform.isIOS;
  test('refuses other platforms without contacting Keychain', () async {
    await expectLater(
      const AppleDraftStore().load(),
      throwsA(
        isA<DraftFileStoreException>().having(
          (e) => e.failure,
          'failure',
          DraftFileFailure.unsupportedPlatform,
        ),
      ),
    );
  }, skip: apple);

  test('only first save creates a key; reviewed recovery reuses it', () async {
    final support = await Directory.systemTemp.createTemp('kd-');
    addTearDown(() => support.delete(recursive: true));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel(protectedKeyChannelName);
    Uint8List? item;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'read') return item;
      expect(call.method, 'create');
      expect(item, isNull);
      item = Uint8List.fromList(call.arguments['data'] as Uint8List);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final store = AppleDraftStore(directory: support);
    final draft = TextWorkspaceDraft.empty().copyWith(sourceText: '月');
    expect(await store.load(), isNull);
    await expectLater(
      store.save(draft, expectedRevision: 'missing'),
      throwsA(isA<DraftConflict>()),
    );
    expect(item, isNull);
    final revision = await store.save(draft, expectedRevision: null);
    expect(item, isNotNull);
    final root = Directory('${support.path}/drafts');
    final backend = await AppleDraftFileBackend.open(directory: root);
    final stem = '${root.path}/${backend.canonicalKey('draft')}';
    final committed = File('$stem.draft');
    final pending = await committed.rename('$stem.pending');
    expect((await store.inspectPending())?.revision, revision);
    expect(
      await store.resumePending(
        pendingRevision: revision,
        expectedRevision: null,
      ),
      revision,
    );
    expect((await store.load())?.draft.sourceText, '月');
    await pending.writeAsBytes([1, 2]);
    final partial = (await store.pendingRevision())!;
    await store.discardPending(
      pendingRevision: partial,
      expectedRevision: revision,
    );
    expect(await pending.exists(), isFalse);
    await committed.rename(pending.path);
    expect(await store.pendingIsEmpty(), isFalse);
    await store.preservePending(pendingRevision: revision);
    expect(await File('$stem.$revision.recovery').exists(), isTrue);
    expect(await store.load(), isNull);
  }, skip: !apple);
}
