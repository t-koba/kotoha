import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/text_document_picker.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.kotoha/text_import');
  const genericNotice = 'Could not import this document.';
  const tooLargeNotice =
      'This source is too large to import. Choose a smaller UTF-8 text input.';
  late Future<Object?> Function() reply;
  late Future<Object?> Function() imageReply;
  late Future<Object?> Function() audioReply;
  late Future<Object?> Function() sharedTextReply;
  Future<void> Function()? onAudioCancel;
  var calls = 0;
  var sharedTextCalls = 0;
  var imageCalls = 0;
  var audioCalls = 0;
  var audioCancelCalls = 0;
  final audioTimingRequests = <bool>[];
  var audioFeatureEnabled = true;
  Map<String, Object> document(
    String text, {
    String name = 'sample.MaRkDoWn',
  }) => {'name': name, 'bytes': Uint8List.fromList(utf8.encode(text))};
  Finder field(String key) => find.byKey(ValueKey(key));
  TextEditingController controller(WidgetTester tester, String key) =>
      tester.widget<TextField>(field(key)).controller!;
  Future<void> open(WidgetTester tester, {String source = ''}) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const KotohaApp());
    await tester.enterText(field('source-text'), source);
    await tester.enterText(field('source-language'), 'ja');
    await tester.enterText(field('target-language-0'), 'en');
    await tester.enterText(field('translation-text-0'), 'manual');
  }

  void preserved(WidgetTester tester, String source) {
    expect(controller(tester, 'source-text').text, source);
    expect(controller(tester, 'source-language').text, 'ja');
    expect(controller(tester, 'target-language-0').text, 'en');
    expect(controller(tester, 'translation-text-0').text, 'manual');
  }

  Future<void> startWorkspace(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const KotohaApp());
    await tester.pumpAndSettle();
  }

  Future<void> notifySharedText(WidgetTester tester) async {
    unawaited(
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('sharedTextAvailable')),
        (_) {},
      ),
    );
    await tester.pumpAndSettle();
  }

  void setModelBusy(WidgetTester tester, bool busy) {
    final panel = tester
        .widgetList<Widget>(
          find.byWidgetPredicate(
            (widget) =>
                widget.runtimeType.toString() == '_ModelManagementPanel',
          ),
        )
        .single;
    (panel as dynamic).onBusyChanged(busy);
  }

  Future<void> tapVisibleAction(WidgetTester tester, Finder button) async {
    await Scrollable.ensureVisible(tester.element(button), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> import(WidgetTester tester) =>
      tapVisibleAction(tester, field('import-source'));

  Future<void> importImage(WidgetTester tester) =>
      tapVisibleAction(tester, field('import-source-image-text'));

  Future<void> importAudio(WidgetTester tester) =>
      tapVisibleAction(tester, field('import-source-audio-text'));

  Future<void> importAudioSubtitles(WidgetTester tester) =>
      tapVisibleAction(tester, field('import-source-audio-subtitles'));

  setUp(() {
    calls = 0;
    imageCalls = 0;
    audioCalls = 0;
    audioCancelCalls = 0;
    audioTimingRequests.clear();
    sharedTextCalls = 0;
    audioFeatureEnabled = true;
    reply = () async => null;
    imageReply = () async => null;
    audioReply = () async => null;
    sharedTextReply = () async => null;
    onAudioCancel = null;
    binding.platformDispatcher.localesTestValue = [const Locale('en')];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'audioTextEnabled') {
        expect(
          defaultTargetPlatform,
          isIn([
            TargetPlatform.android,
            TargetPlatform.iOS,
            TargetPlatform.macOS,
          ]),
        );
        return (defaultTargetPlatform == TargetPlatform.iOS ||
                defaultTargetPlatform == TargetPlatform.macOS) &&
            audioFeatureEnabled;
      }
      if (call.method == 'takeSharedText') {
        expect(defaultTargetPlatform, TargetPlatform.android);
        sharedTextCalls++;
        return sharedTextReply();
      }
      if (call.method == 'open') {
        expect(call.arguments, {'maxBytes': maxTextImportBytes});
        calls++;
        return reply();
      }
      if (call.method == 'openImageText') {
        expect(defaultTargetPlatform, TargetPlatform.iOS);
        expect(call.arguments, {
          'maxBytes': maxTextImportBytes,
          'sourceLanguage': 'ja',
        });
        imageCalls++;
        return imageReply();
      }
      if (call.method == 'openAudioText') {
        expect(defaultTargetPlatform, TargetPlatform.iOS);
        final arguments = call.arguments as Map;
        expect(arguments, {
          'maxBytes': maxAudioImportBytes,
          'sourceLanguage': 'ja',
          'requestId': startsWith('audio-'),
          'includeTiming': isA<bool>(),
        });
        audioTimingRequests.add(arguments['includeTiming'] as bool);
        audioCalls++;
        return audioReply();
      }
      if (call.method == 'cancelAudioText') {
        expect(defaultTargetPlatform, TargetPlatform.iOS);
        expect((call.arguments as Map)['requestId'], startsWith('audio-'));
        audioCancelCalls++;
        await onAudioCancel?.call();
        return null;
      }
      fail('Unexpected text-import method ${call.method}');
    });
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    binding.platformDispatcher.clearLocalesTestValue();
    debugDefaultTargetPlatformOverride = null;
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    void mobileTest(String name, WidgetTesterCallback body) {
      testWidgets('$platform $name', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          await body(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    mobileTest('shows image and audio recognition only on iOS', (tester) async {
      await open(tester);
      expect(
        field('import-source-image-text'),
        platform == TargetPlatform.iOS ? findsOneWidget : findsNothing,
      );
      expect(
        field('import-source-audio-text'),
        platform == TargetPlatform.iOS ? findsOneWidget : findsNothing,
      );
      expect(
        field('import-source-audio-subtitles'),
        platform == TargetPlatform.iOS ? findsOneWidget : findsNothing,
      );
    });

    if (platform == TargetPlatform.iOS) {
      mobileTest('audio import stays hidden while deployment gate is off', (
        tester,
      ) async {
        audioFeatureEnabled = false;
        await open(tester);
        expect(field('import-source-image-text'), findsOneWidget);
        expect(field('import-source-audio-text'), findsNothing);
        expect(field('import-source-audio-subtitles'), findsNothing);
      });

      mobileTest(
        'image text cancellation, failure and consent preserve drafts',
        (tester) async {
          await open(tester, source: 'keep');
          await importImage(tester);
          preserved(tester, 'keep');
          expect(imageCalls, 1);
          expect(find.byType(AlertDialog), findsNothing);
          expect(find.byType(SnackBar), findsNothing);

          imageReply = () async => throw PlatformException(
            code: 'image_language_unavailable',
            message: 'private/path',
          );
          await importImage(tester);
          preserved(tester, 'keep');
          expect(
            find.textContaining(
              'Image text recognition does not support this source-language code',
            ),
            findsOneWidget,
          );
          expect(find.textContaining('private'), findsNothing);

          imageReply = () async => 'recognized image text';
          await importImage(tester);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          preserved(tester, 'keep');

          await importImage(tester);
          await tester.tap(find.text('Replace'));
          await tester.pumpAndSettle();
          preserved(tester, 'recognized image text');
          expect(imageCalls, 4);
        },
      );

      mobileTest('audio cancellation, failure and consent preserve drafts', (
        tester,
      ) async {
        await open(tester, source: 'keep');
        await importAudio(tester);
        preserved(tester, 'keep');
        expect(audioCalls, 1);

        audioReply = () async => throw PlatformException(
          code: 'audio_on_device_unavailable',
          message: '/private/path',
        );
        await importAudio(tester);
        preserved(tester, 'keep');
        expect(
          find.textContaining('On-device speech recognition is unavailable'),
          findsOneWidget,
        );
        expect(find.textContaining('private'), findsNothing);

        audioReply = () async => 'recognized audio text';
        await importAudio(tester);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        preserved(tester, 'keep');

        await importAudio(tester);
        await tester.tap(find.text('Replace'));
        await tester.pumpAndSettle();
        preserved(tester, 'recognized audio text');
        expect(audioCalls, 4);
      });

      mobileTest(
        'timed speech import is editable and fails without replacing a draft',
        (tester) async {
          await open(tester, source: 'keep');
          audioReply = () async => {'text': 'Hi.', 'segments': const []};
          await importAudioSubtitles(tester);
          preserved(tester, 'keep');
          expect(audioTimingRequests, [true]);
          expect(
            find.textContaining('Speech timings were not usable for subtitles'),
            findsOneWidget,
          );

          audioReply = () async => {
            'text': 'Hi.',
            'segments': [
              {
                'startSeconds': 0.0,
                'durationSeconds': 0.8,
                'textRangeStart': 0,
                'textRangeLength': 2,
              },
            ],
          };
          await importAudioSubtitles(tester);
          expect(audioTimingRequests, [true, true]);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          preserved(tester, 'keep');

          await importAudioSubtitles(tester);
          await tester.tap(find.text('Replace'));
          await tester.pumpAndSettle();
          expect(
            controller(tester, 'source-text').text,
            startsWith('WEBVTT\n'),
          );
          expect(field('subtitle-timing-edit'), findsOneWidget);
          expect(audioTimingRequests, [true, true, true]);
        },
      );

      mobileTest('audio cancel wins a late result and stops the import', (
        tester,
      ) async {
        final selected = Completer<Object?>();
        audioReply = () => selected.future;
        onAudioCancel = () async {
          if (!selected.isCompleted) selected.complete('late audio text');
        };
        await open(tester, source: 'keep');
        await importAudio(tester);
        expect(field('cancel-audio-text-import'), findsOneWidget);
        await tester.tap(field('cancel-audio-text-import'));
        await tester.pumpAndSettle();
        preserved(tester, 'keep');
        expect(audioCalls, 1);
        expect(audioCancelCalls, 1);
        expect(find.byType(AlertDialog), findsNothing);
      });

      mobileTest('language edits during audio recognition keep the draft', (
        tester,
      ) async {
        final selected = Completer<Object?>();
        audioReply = () => selected.future;
        await open(tester, source: 'keep');
        await importAudio(tester);
        controller(tester, 'source-language').text = 'en';
        selected.complete('stale recognized text');
        await tester.pumpAndSettle();
        expect(controller(tester, 'source-text').text, 'keep');
        expect(controller(tester, 'source-language').text, 'en');
        expect(controller(tester, 'target-language-0').text, 'en');
        expect(controller(tester, 'translation-text-0').text, 'manual');
        expect(
          find.textContaining(
            'The source text or language changed during transcription',
          ),
          findsOneWidget,
        );
      });

      mobileTest('language edits during image recognition keep the draft', (
        tester,
      ) async {
        final selected = Completer<Object?>();
        imageReply = () => selected.future;
        await open(tester, source: 'keep');
        await importImage(tester);
        controller(tester, 'source-language').text = 'en';
        selected.complete('stale recognized text');
        await tester.pumpAndSettle();
        expect(controller(tester, 'source-text').text, 'keep');
        expect(controller(tester, 'source-language').text, 'en');
        expect(controller(tester, 'target-language-0').text, 'en');
        expect(controller(tester, 'translation-text-0').text, 'manual');
        expect(
          find.textContaining('The source text or source language changed'),
          findsOneWidget,
        );
      });
    }

    if (platform == TargetPlatform.android) {
      mobileTest('consumes a cold-start plain-text share once', (tester) async {
        sharedTextReply = () async => {'text': 'shared source'};
        await startWorkspace(tester);
        expect(controller(tester, 'source-text').text, 'shared source');
        expect(sharedTextCalls, 1);
        await tester.pump();
        expect(sharedTextCalls, 1);
      });

      mobileTest('warm share uses replacement consent and preserves edits', (
        tester,
      ) async {
        await startWorkspace(tester);
        await tester.enterText(field('source-text'), 'keep');
        await tester.enterText(field('source-language'), 'ja');
        await tester.enterText(field('target-language-0'), 'en');
        await tester.enterText(field('translation-text-0'), 'manual');
        await tester.pumpAndSettle();
        sharedTextReply = () async => {'text': 'shared source'};
        await notifySharedText(tester);
        expect(sharedTextCalls, 2);
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        preserved(tester, 'keep');
        expect(sharedTextCalls, 2);

        sharedTextReply = () async => {'text': 'accepted shared source'};
        await notifySharedText(tester);
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text('Replace'));
        await tester.pumpAndSettle();
        preserved(tester, 'accepted shared source');
        expect(sharedTextCalls, 3);
      });

      mobileTest('retains a share until model management is idle', (
        tester,
      ) async {
        await startWorkspace(tester);
        await tester.enterText(field('source-text'), 'keep');
        await tester.enterText(field('source-language'), 'ja');
        await tester.enterText(field('target-language-0'), 'en');
        await tester.enterText(field('translation-text-0'), 'manual');
        await tester.pumpAndSettle();
        sharedTextReply = () async => {'text': 'shared source'};

        setModelBusy(tester, true);
        await tester.pump();
        await notifySharedText(tester);
        expect(sharedTextCalls, 2);
        preserved(tester, 'keep');
        expect(find.byType(AlertDialog), findsNothing);

        setModelBusy(tester, false);
        await tester.pumpAndSettle();
        expect(sharedTextCalls, 2);
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text('Replace'));
        await tester.pumpAndSettle();
        preserved(tester, 'shared source');
        expect(sharedTextCalls, 2);
      });

      mobileTest('keeps shared text across a canceled workspace restore', (
        tester,
      ) async {
        await startWorkspace(tester);
        await tester.enterText(field('source-text'), 'keep');
        await tester.enterText(field('source-language'), 'ja');
        await tester.enterText(field('target-language-0'), 'en');
        await tester.enterText(field('translation-text-0'), 'manual');
        await tester.pumpAndSettle();
        final initialSharedTextCalls = sharedTextCalls;
        final selected = Completer<Object?>();
        reply = () => selected.future;
        await tester.ensureVisible(field('restore-workspace'));
        await tester.tap(field('restore-workspace'));
        await tester.pumpAndSettle();

        final shares = <Object?>[
          {'text': 'first shared source'},
          {'text': 'later shared source'},
        ];
        sharedTextReply = () async => shares.removeAt(0);
        await notifySharedText(tester);
        expect(sharedTextCalls, initialSharedTextCalls + 1);
        await notifySharedText(tester);
        expect(sharedTextCalls, initialSharedTextCalls + 1);
        preserved(tester, 'keep');
        expect(find.byType(AlertDialog), findsNothing);

        selected.complete(null);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        preserved(tester, 'keep');
        await tester.tap(find.text('Replace'));
        await tester.pumpAndSettle();
        preserved(tester, 'first shared source');
        expect(sharedTextCalls, initialSharedTextCalls + 2);
        expect(find.byType(AlertDialog), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        preserved(tester, 'first shared source');
        expect(sharedTextCalls, initialSharedTextCalls + 2);
        expect(find.byType(AlertDialog), findsNothing);
      });

      mobileTest('defers a share if model work starts during handoff', (
        tester,
      ) async {
        await startWorkspace(tester);
        await tester.enterText(field('source-text'), 'keep');
        await tester.enterText(field('source-language'), 'ja');
        await tester.enterText(field('target-language-0'), 'en');
        await tester.enterText(field('translation-text-0'), 'manual');
        await tester.pumpAndSettle();
        final selected = Completer<Object?>();
        sharedTextReply = () => selected.future;
        unawaited(
          tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              const MethodCall('sharedTextAvailable'),
            ),
            (_) {},
          ),
        );
        await tester.pump();
        expect(sharedTextCalls, 2);

        setModelBusy(tester, true);
        await tester.pump();
        selected.complete({'text': 'shared source'});
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        preserved(tester, 'keep');
        expect(sharedTextCalls, 2);

        setModelBusy(tester, false);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(sharedTextCalls, 2);
        await tester.tap(find.text('Replace'));
        await tester.pumpAndSettle();
        preserved(tester, 'shared source');
      });

      mobileTest('oversized shared text leaves the source unchanged', (
        tester,
      ) async {
        await open(tester, source: 'keep');
        sharedTextReply = () async => {'error': 'too_large'};
        await notifySharedText(tester);
        preserved(tester, 'keep');
        expect(find.textContaining(tooLargeNotice), findsOneWidget);
      });
    }

    mobileTest(
      'channel cancellation then BOM import; lifecycle preserves drafts',
      (tester) async {
        await open(tester);
        await import(tester);
        preserved(tester, '');
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        reply = () async => document('\uFEFF# 日本語\nمرحبا 🌏');
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await import(tester);
        preserved(tester, '# 日本語\nمرحبا 🌏');
        expect(calls, 2);
      },
    );

    for (final failure in [
      'name',
      'extension',
      'bytes',
      'size',
      'shape',
      'UTF-8',
      'native',
      'native-type',
      'native-size',
    ]) {
      mobileTest('$failure fails closed without leaking details', (
        tester,
      ) async {
        final sizeFailure = failure == 'size' || failure == 'native-size';
        reply = () async => switch (failure) {
          'name' => {'bytes': Uint8List(0)},
          'extension' => document('no', name: 'private.exe'),
          'bytes' => {
            'name': 'sample.txt',
            'bytes': [65],
          },
          'size' => {
            'name': 'sample.txt',
            'bytes': Uint8List(maxTextImportBytes + 1),
          },
          'shape' => 'private/path',
          'UTF-8' => {
            'name': 'sample.txt',
            'bytes': Uint8List.fromList([0xc3, 0x28]),
          },
          'native-type' => throw PlatformException(
            code: 'unsupported_type',
            message: 'private/path',
          ),
          'native-size' => throw PlatformException(
            code: 'too_large',
            message: 'private/path',
          ),
          _ => throw PlatformException(
            code: 'read_failed',
            message: 'private/path',
          ),
        };
        await open(tester, source: 'keep');
        await import(tester);
        preserved(tester, 'keep');
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.textContaining(sizeFailure ? tooLargeNotice : genericNotice),
          findsOneWidget,
        );
        expect(
          find.textContaining(sizeFailure ? genericNotice : tooLargeNotice),
          findsNothing,
        );
        expect(find.textContaining('private'), findsNothing);
      });
    }

    mobileTest('uses the Japanese too-large import notice', (tester) async {
      binding.platformDispatcher.localesTestValue = const [Locale('ja')];
      reply = () async =>
          throw PlatformException(code: 'too_large', message: 'private/path');
      await open(tester, source: 'keep');
      await import(tester);
      preserved(tester, 'keep');
      expect(
        find.text('この入力は大きすぎて読み込めません。小さいUTF-8テキストを選んでください。'),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('private'), findsNothing);
    });

    mobileTest('consent and edits during native read or confirmation', (
      tester,
    ) async {
      await open(tester, source: 'keep');
      reply = () async => document('imported');
      await import(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      preserved(tester, 'keep');
      await import(tester);
      controller(tester, 'source-text').text = 'new edit';
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      preserved(tester, 'new edit');
      final selected = Completer<Object?>();
      reply = () => selected.future;
      await import(tester);
      expect(
        tester.widget<OutlinedButton>(field('import-source')).onPressed,
        isNull,
      );
      controller(tester, 'source-text').text = 'during read';
      controller(tester, 'source-text').text =
          'new edit'; // Undo still invalidates the request.
      selected.complete(document('ignored'));
      await tester.pumpAndSettle();
      preserved(tester, 'new edit');
      reply = () async => document('accepted');
      await import(tester);
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      preserved(tester, 'accepted');
      await tester.enterText(field('source-text'), 'manual edit');
      preserved(tester, 'manual edit');
    });
  }

  testWidgets('macOS exposes configured image and audio recognition actions', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await open(tester);
      expect(field('import-source-image-text'), findsOneWidget);
      expect(field('import-source-audio-text'), findsOneWidget);
      expect(find.text('Transcribe audio file'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('macOS hides audio recognition when its deployment gate is off', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      audioFeatureEnabled = false;
      await open(tester);
      expect(field('import-source-image-text'), findsOneWidget);
      expect(field('import-source-audio-text'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Windows exposes still-image recognition without audio actions', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await open(tester);
      expect(field('import-source-image-text'), findsOneWidget);
      expect(field('import-source-audio-text'), findsNothing);
      expect(find.text('Transcribe audio file'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
