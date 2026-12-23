import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/html_document.dart';

void main() {
  group('htmlDocumentText', () {
    test('keeps headings, paragraphs and line breaks', () {
      const page = '''
<!doctype html>
<html><head><title>Ignored</title><style>p { color: red; }</style></head>
<body>
  <h1>Title</h1>
  <p>Hello <b>bold</b> &amp; world</p>
  <h3>Section</h3>
  <p>Second<br>line</p>
</body></html>''';

      expect(
        htmlDocumentText(page),
        '# Title\n\n'
        'Hello bold & world\n\n'
        '### Section\n\n'
        'Second\nline\n',
      );
    });

    test('indents nested list items', () {
      const page = '<ul><li>one</li><li>two<ul><li>nested</li></ul></li></ul>';

      expect(htmlDocumentText(page), '- one\n- two\n  - nested\n');
    });

    test('reads table rows as tab-separated lines', () {
      const page =
          '<table><tr><th>a</th><th>b</th></tr>'
          '<tr><td>c</td><td></td></tr></table>';

      expect(htmlDocumentText(page), 'a\tb\nc\n');
    });

    test('keeps inline runs together and their link targets', () {
      const page =
          '<div>Hello <b>world</b> <a href="https://example.com">docs</a></div>';

      expect(
        htmlDocumentText(page),
        'Hello world docs (https://example.com)\n',
      );
    });

    test('reads bare inline content under a section as one paragraph', () {
      const page = '<section>Bare <i>text</i><p>Next</p>and more</section>';

      expect(htmlDocumentText(page), 'Bare text\n\nNext\n\nand more\n');
    });

    test('keeps block structure inside inline containers', () {
      expect(
        htmlDocumentText('<center><p>Hello</p><p>world</p></center>'),
        'Hello\n\nworld\n',
      );
      expect(
        htmlDocumentText('<a href="/x"><h2>Title</h2><p>Desc</p></a>'),
        '## Title\n\nDesc\n',
      );
      expect(
        htmlDocumentText('<a href="/x"><ul><li>one</li></ul></a>'),
        '- one\n',
      );
    });

    test('keeps link targets after their text', () {
      const page =
          '<p>See <a href="https://example.com/x">the docs</a> '
          'and <a href="#top">top</a>.</p>';

      expect(
        htmlDocumentText(page),
        'See the docs (https://example.com/x) and top.\n',
      );
      expect(
        htmlDocumentText('<p><a href="https://e.com">https://e.com</a></p>'),
        'https://e.com\n',
      );
    });

    test('keeps blockquotes, preformatted text and rules', () {
      const page =
          '<blockquote><p>quoted</p></blockquote>'
          '<pre>  code\n  more</pre><hr>';

      expect(htmlDocumentText(page), '> quoted\n\n  code\n  more\n\n---\n');
    });

    test('skips scripts, styles, forms and embedded media', () {
      const page =
          '<body><p>keep</p><script>alert("x")</script>'
          '<form><input value="v"><button>go</button></form>'
          '<svg><text>s</text></svg></body>';

      expect(htmlDocumentText(page), 'keep\n');
    });

    test('recovers from malformed markup and reads empty input', () {
      expect(htmlDocumentText('<p>unclosed <b>bold'), 'unclosed bold\n');
      expect(htmlDocumentText(''), '');
    });
  });
}
