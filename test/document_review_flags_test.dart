import 'dart:async';
import 'dart:isolate';

import 'package:kotoha/document_review_flags.dart';
import 'package:flutter_test/flutter_test.dart';

void _detectFlagsInIsolate(List<Object> args) {
  final text = args[0] as String;
  final reply = args[1] as SendPort;
  reply.send(detectDocumentReviewFlags(text).toList());
}

void main() {
  group('local review flags', () {
    test('flags all four review categories in stable order', () {
      final flags = detectDocumentReviewFlags(
        'Version 2 for {name}: https://example.com `v1`',
      );
      expect(flags.toList(), [
        DocumentReviewFlag.number,
        DocumentReviewFlag.link,
        DocumentReviewFlag.placeholder,
        DocumentReviewFlag.code,
      ]);
    });

    test('flags decimal digits from non-ASCII scripts too', () {
      expect(detectDocumentReviewFlags('バージョン２'), {DocumentReviewFlag.number});
      expect(detectDocumentReviewFlags('النسخة ٣'), {
        DocumentReviewFlag.number,
      });
      expect(detectDocumentReviewFlags('１２３ and ٤٥٦'), {
        DocumentReviewFlag.number,
      });
      expect(detectDocumentReviewFlags('no digits here'), isEmpty);
    });

    test('leaves ordinary text unflagged', () {
      expect(detectDocumentReviewFlags('plain words only'), isEmpty);
      // An unmatched backtick is not a code span.
      expect(detectDocumentReviewFlags('a ` b'), isEmpty);
    });

    test('flags an email with an internationalized domain', () {
      expect(detectDocumentReviewFlags('連絡先: editor@例え.テスト'), {
        DocumentReviewFlag.link,
      });
    });

    test('flags addresses with valid local-part punctuation', () {
      expect(detectDocumentReviewFlags('Contact ops!@example.com'), {
        DocumentReviewFlag.link,
      });
      expect(detectDocumentReviewFlags("o'connor+tag@example.com"), {
        DocumentReviewFlag.link,
      });
    });

    test('an address-like token without a domain dot stays responsive', () {
      final flags = detectDocumentReviewFlags('a@${'b-' * 20000}b!');
      expect(flags, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 3)));

    test('long text without an address stays responsive', () {
      final flags = detectDocumentReviewFlags('${'b-' * 20000}b!');
      expect(flags, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 3)));

    test(
      'a long failing local run with a dot-terminated domain stays responsive',
      () async {
        // A synchronous test body cannot be interrupted by `timeout`, so the
        // call runs in a killable isolate with a hard reply deadline.
        final replies = ReceivePort();
        Isolate? isolate;
        try {
          isolate = await Isolate.spawn(_detectFlagsInIsolate, <Object>[
            '!' * 20000 + '@b-.',
            replies.sendPort,
          ]);
          final flags = await replies.first.timeout(
            const Duration(seconds: 3),
            onTimeout: () => throw TimeoutException(
              'email hint detection did not finish within 3 seconds',
              const Duration(seconds: 3),
            ),
          );
          expect(flags, isEmpty);
        } finally {
          replies.close();
          isolate?.kill(priority: Isolate.immediate);
        }
      },
      timeout: const Timeout(Duration(seconds: 8)),
    );

    test('a mention followed by unrelated prose stays unflagged', () async {
      // A synchronous test body cannot be interrupted by `timeout`, so the
      // call runs in a killable isolate with a hard reply deadline.
      final replies = ReceivePort();
      Isolate? isolate;
      try {
        isolate = await Isolate.spawn(_detectFlagsInIsolate, <Object>[
          '${'word-' * 3000} @team See the notes.',
          replies.sendPort,
        ]);
        final flags = await replies.first.timeout(
          const Duration(seconds: 3),
          onTimeout: () => throw TimeoutException(
            'email hint detection did not finish within 3 seconds',
            const Duration(seconds: 3),
          ),
        );
        expect(flags, isEmpty);
      } finally {
        replies.close();
        isolate?.kill(priority: Isolate.immediate);
      }
    }, timeout: const Timeout(Duration(seconds: 8)));

    test('long text without a marker stays responsive in an isolate', () async {
      // No '@' is present, so the hint scan never starts a domain or
      // local run; the isolate still bounds the wall-clock cost.
      final replies = ReceivePort();
      Isolate? isolate;
      try {
        isolate = await Isolate.spawn(_detectFlagsInIsolate, <Object>[
          '${'b-' * 20000}b!',
          replies.sendPort,
        ]);
        final flags = await replies.first.timeout(
          const Duration(seconds: 3),
          onTimeout: () => throw TimeoutException(
            'email hint detection did not finish within 3 seconds',
            const Duration(seconds: 3),
          ),
        );
        expect(flags, isEmpty);
      } finally {
        replies.close();
        isolate?.kill(priority: Isolate.immediate);
      }
    }, timeout: const Timeout(Duration(seconds: 8)));

    test('keeps flagging malformed dot-atom email hints', () {
      expect(detectDocumentReviewFlags('user@example..com'), {
        DocumentReviewFlag.link,
      });
      expect(detectDocumentReviewFlags('user@exa..mple.com'), {
        DocumentReviewFlag.link,
      });
    });

    test('recognizes email links and percent placeholders', () {
      expect(detectDocumentReviewFlags('mail user@example.com'), {
        DocumentReviewFlag.link,
      });
      expect(detectDocumentReviewFlags('count %COUNT%'), {
        DocumentReviewFlag.placeholder,
      });
    });

    group('structure preservation hints', () {
      test('reports each source category the translation lacks', () {
        final inventory = StructureInventory.fromSource(
          'Version 2 for {name}: https://example.com/a.',
        );
        expect(inventory.missingFrom('バージョン 2: https://example.com/a'), [
          StructureItem(StructureItemKind.placeholder, '{name}'),
        ]);
        expect(inventory.missingFrom('バージョン {name}: https://example.com/a'), [
          StructureItem(StructureItemKind.number, '2'),
        ]);
        expect(inventory.missingFrom('バージョン 2: {name}'), [
          StructureItem(StructureItemKind.link, 'https://example.com/a'),
        ]);
      });

      test('reports missing document block and table structure', () {
        const source = '## Guide\n\n- Item\n\n```txt\ncode\n```\n\nkey\tvalue';
        final inventory = StructureInventory.fromSource(source);
        expect(inventory.missingFrom('Guide\n\nItem\n\ncode\n\nkey value'), [
          const StructureItem(StructureItemKind.heading, '2'),
          const StructureItem(StructureItemKind.listItem, ''),
          const StructureItem(StructureItemKind.codeBlock, ''),
          const StructureItem(StructureItemKind.tabSeparator, ''),
        ]);
        expect(
          inventory.missingFrom(
            '## Guide\n\n- Item\n\n```txt\ncode\n```\n\nkey\tvalue',
          ),
          isEmpty,
        );
      });

      test('a fully carried-over translation has no missing items', () {
        final inventory = StructureInventory.fromSource(
          'Version 2 for {name}: https://example.com/a.',
        );
        expect(
          inventory.missingFrom('{name} のバージョン 2: https://example.com/a'),
          isEmpty,
        );
      });

      test('digits inside a placeholder or link are not separate numbers', () {
        final inventory = StructureInventory.fromSource(
          '{count2} https://example.com/v2',
        );
        expect(
          inventory.missingFrom('{count2} https://example.com/v2'),
          isEmpty,
        );
        expect(inventory.missingFrom('https://example.com/v2'), [
          StructureItem(StructureItemKind.placeholder, '{count2}'),
        ]);
      });

      test('reports missing inline code spans as code', () {
        final inventory = StructureInventory.fromSource(
          'Run `kotoha --version` now.',
        );
        expect(inventory.missingFrom('今すぐ実行'), [
          StructureItem(StructureItemKind.code, '`kotoha --version`'),
        ]);
        expect(inventory.missingFrom('`kotoha --version` を実行'), isEmpty);
      });

      test('tokens inside a code span are not separate items', () {
        final inventory = StructureInventory.fromSource('`{n} 2`');
        expect(inventory.missingFrom('{n} 2'), [
          StructureItem(StructureItemKind.code, '`{n} 2`'),
        ]);
        expect(inventory.missingFrom('`{n} 2`'), isEmpty);
        expect(
          StructureInventory.fromSource('a ` b').missingFrom('a b'),
          isEmpty,
        );
      });

      test('compares occurrences, not just presence', () {
        final inventory = StructureInventory.fromSource('{n} {n} 7 and 7');
        expect(inventory.missingFrom('{n} 7'), [
          StructureItem(StructureItemKind.placeholder, '{n}'),
          StructureItem(StructureItemKind.number, '7'),
        ]);
        expect(inventory.missingFrom('{n} {n} 7 7'), isEmpty);
      });

      test('matches exact text only, including localized numerals', () {
        final inventory = StructureInventory.fromSource('2');
        expect(inventory.missingFrom('２'), [
          StructureItem(StructureItemKind.number, '2'),
        ]);
        expect(inventory.missingFrom('2'), isEmpty);
      });

      test('extra translation tokens do not create missing items', () {
        final inventory = StructureInventory.fromSource('{name}');
        expect(
          inventory.missingFrom('{name} さん 3 https://example.com'),
          isEmpty,
        );
      });

      test('an empty translation reports every source item', () {
        final inventory = StructureInventory.fromSource('2 {name}');
        expect(inventory.missingFrom(''), [
          StructureItem(StructureItemKind.number, '2'),
          StructureItem(StructureItemKind.placeholder, '{name}'),
        ]);
      });

      test('a token cut by the check bound is never reported', () {
        final padding = 'x' * (maxStructureCheckLength - 1);
        final inventory = StructureInventory.fromSource('${padding}12');
        expect(inventory.missingFrom(''), isEmpty);
        final within = StructureInventory.fromSource(
          '${'x' * 10}12${'y' * maxStructureCheckLength}',
        );
        expect(within.missingFrom(''), [
          StructureItem(StructureItemKind.number, '12'),
        ]);
        final tabAtBound = StructureInventory.fromSource(
          '${'x' * (maxStructureCheckLength - 1)}\tmore',
        );
        expect(tabAtBound.missingFrom(''), [
          const StructureItem(StructureItemKind.tabSeparator, ''),
        ]);
      });

      test('ignores source tokens beyond the check bound', () {
        final source = '${'x' * maxStructureCheckLength} {late} 9';
        final inventory = StructureInventory.fromSource(source);
        expect(inventory.missingFrom(''), isEmpty);
      });
    });
  });
}
