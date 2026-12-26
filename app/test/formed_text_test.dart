// A page copied with "Select all" is its article: the headline found, and the
// menus, buttons, comments and other stories round it left out. What is no
// page is left as it was copied.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/article.dart';
import 'package:tomevoice_spike/formed_text.dart';

String para(String about, int n) => 'The $about in the valley was harder this year than the last one, said the growers of field $n, '
    'who had waited for the rain since the spring and had begun to doubt that it would come at all before the harvest.';

String menu(Iterable<String> items) => items.join('\n');

const _nav = ['Skip to content', 'News', 'Opinion', 'Culture', 'Sport', 'Search', 'Sign in', 'Subscribe'];
const _foot = [
  'Related articles', 'Ten pictures of the week', 'A new bridge for the old town', 'What the minister said', //
  'Most read', 'Weather', 'Football results', 'About us', 'Privacy policy', '© 2026 The Valley Post',
];

void main() {
  group('words alone', () {
    final body = [for (var i = 0; i < 6; i++) para('rice', i)];

    test('a page is its article, under its headline', () {
      final got = formText(menu([
        ..._nav, 'Home', 'Culture', 'A hard year for rice in the valley', 'By Jane Doe', '24 December 2026, 10:15', //
        'Share', 'Facebook', 'WhatsApp', 'Copy link', '4 min read', //
        ...body.take(3), 'Advertisement', 'Read more: A new bridge for the old town', 'After the rain', ...body.skip(3), //
        ..._foot,
      ]))!;
      expect(got.title, 'A hard year for rice in the valley');
      expect(got.text.split('\n\n'), ['By Jane Doe', ...body.take(3), 'After the rain', ...body.skip(3)]);
      expect(got.left, greaterThan(40));
      final page = bodyOfText(got.text);
      expect(page, contains('<h2>After the rain</h2>'));
      expect('<p>'.allMatches(page), hasLength(7));
    });

    test('and a Greek one, without its readers’ comments', () {
      String line(int n) => 'Η σοδειά του ρυζιού στην κοιλάδα ήταν φέτος πιο δύσκολη από πέρυσι, λένε οι παραγωγοί του χωριού $n, '
          'που περίμεναν τη βροχή από την άνοιξη και είχαν αρχίσει να αμφιβάλλουν αν θα έρθει πριν από τον θερισμό.';
      final body = [for (var i = 0; i < 6; i++) line(i)];
      final got = formText(menu([
        'Μενού', 'Αρχική', 'Πολιτική', 'Οικονομία', 'Πολιτισμός', 'Δύσκολη χρονιά για το ρύζι στην κοιλάδα', //
        'Του Γιάννη Παπαδάκη', 'Δευτέρα 21/12/2026', 'Κοινοποίηση', ...body.take(4), 'Διαφήμιση', //
        'Διαβάστε επίσης: Νέα γέφυρα στην πόλη', ...body.skip(4), 'Σχόλια (2)', //
        'Πολύ σωστά όλα αυτά που γράφετε, και μακάρι να τα διαβάσουν όσοι αποφασίζουν για εμάς χωρίς να μας ρωτούν ποτέ.',
        'Σχετικά άρθρα', 'Νέα γέφυρα στην πόλη',
      ]))!;
      expect(got.title, 'Δύσκολη χρονιά για το ρύζι στην κοιλάδα');
      expect(got.text.split('\n\n'), ['Του Γιάννη Παπαδάκη', ...body]);
    });

    test('a passage, a note and a poem are left alone', () {
      expect(formText(body.join('\n\n')), isNull, reason: 'nothing to put right');
      expect(formText('Milk\nBread\nRice\nCall Jane about the bridge.'), isNull);
      expect(formText([for (var i = 0; i < 40; i++) 'A line of verse, no more than this'].join('\n')), isNull);
    });

    test('a passage under its headline has it for a title, and loses nothing', () {
      final got = formText('A hard year for rice in the valley\n\n${body.join('\n\n')}')!;
      expect(got.title, 'A hard year for rice in the valley');
      expect(got.text, body.join('\n\n'));
      expect(got.left, 0);
    });

    test('a question between paragraphs is a heading, and a credit is no part of the text', () {
      final page = bodyOfText([body[0], 'What comes next?', body[1], 'Photo: A. Smith/Agency', body[2], 'He said it & left.'].join('\n'));
      expect(page, contains('<h2>What comes next?</h2>'));
      expect(page, contains('<figcaption>Photo: A. Smith/Agency</figcaption>'));
      expect(page, contains('<p>He said it &amp; left.</p>'));
    });
  });

  group('copied with its look', () {
    String links(Iterable<String> items) => '<ul>${[for (final i in items) '<li><a href="https://valley.example/${i.hashCode}">$i</a></li>'].join()}</ul>';
    final body = [for (var i = 0; i < 6; i++) '<p>${para('rice', i)}</p>'];
    final page = '<meta charset="utf-8"><header><a href="https://valley.example/"><img src="https://valley.example/logo.png"></a>'
        '<nav>${links(_nav)}</nav></header><main><h1>A hard year for rice in the valley</h1>'
        '<p><img src="https://valley.example/field.jpg" width="900"></p>${body.take(3).join()}'
        '<h2>After the rain</h2><p>As <a href="https://other.example/study">a study</a> of the valley has it, the rain comes later every year.</p>'
        '<iframe src="https://www.youtube.com/embed/abcdefghijk"></iframe>${body.skip(3).join()}</main>'
        '<aside><h2>Most read</h2>${links(_foot)}</aside><footer>${links(_foot)}</footer>';

    test('a page is its article, with its headings, links, pictures and videos', () {
      final got = articleInCopy(page)!;
      expect(got.title, 'A hard year for rice in the valley');
      expect(got.text, startsWith('The rice in the valley'));
      expect(got.text, isNot(contains('Football')));
      expect(got.left, greaterThan(20));
      final made = pastedDocument('<h1>${got.title}</h1>${got.html}', 'x');
      expect(made.title, got.title);
      expect(made.html, contains('<h2>After the rain</h2>'));
      expect(made.html, contains('<a href="https://other.example/study">a study</a>'));
      expect(made.html, contains('Video on YouTube'));
      expect(made.html, contains('data-href="https://www.youtube.com/watch?v=abcdefghijk"'));
      expect(made.images.values, contains(Uri.parse('https://valley.example/field.jpg')));
      expect(made.images.values, isNot(contains(Uri.parse('https://valley.example/logo.png'))));
    });

    const table = '<table><caption>Sacks by year</caption><tbody><tr><th>Year</th><th>Sacks</th></tr><tr><td>1901</td><td>300</td></tr>'
        '<tr><td>1902</td><td>280</td></tr></tbody></table>';

    test('a small table stays one, copied with a page or in a passage', () {
      const rows = '<table data-cells=""><tr><th>Year</th><th>Sacks</th></tr><tr><td>1901</td><td>300</td></tr>';
      final got = articleInCopy(page.replaceFirst('<h2>After', '$table<h2>After'))!;
      for (final html in [got.html, '<p>${para('rice', 1)}</p>$table<p>${para('rice', 2)}</p>']) {
        expect(pastedDocument(html, 'Rice').html, allOf(contains(rows), matches(RegExp(r'Sacks by year\s*</figcaption>'))));
      }
    });

    test('a short page is one too, by its menu and its foot', () {
      final got = articleInCopy('<nav><a href="https://valley.example/">Home</a> <a href="https://valley.example/n">News</a></nav>'
          '<article><h1>Rice</h1>${body.join()}</article><footer>All rights reserved</footer>')!;
      expect(got.title, 'Rice');
      expect(got.text, isNot(anyOf(contains('News'), contains('rights reserved'))));
    });

    test('a passage of one is left as it was copied', () {
      expect(articleInCopy('<h1>Rice</h1>${body.join()}'), isNull);
      expect(articleInCopy('<p>Two <b>words</b>.</p>'), isNull);
    });
  });
}
