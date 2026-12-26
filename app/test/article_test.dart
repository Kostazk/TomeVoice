import 'dart:io';
// Reading a web page as an article: five saved-page shapes, each wrapped in
// the furniture real sites put round their text, the pages to refuse, and
// the forgiving parser underneath.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article.dart';
import 'package:tomevoice_spike/html_tree.dart';

import 'article_pages.dart';

/// The article as the app makes it a book: its HTML through the documents
/// package, under a .html name.
Book bookOf(Article a) => ingestBytes(Uint8List.fromList(utf8.encode(a.html)), filename: 'article.html');

/// What the voice says, a sentence a line (silent note markers left out).
String spoken(Book book) => [
      for (final u in flattenSpeakable(book)) spokenText(u.text, u.silent).text,
    ].join('\n');

List<Block> blocksOf(Book book) => [for (final s in book.sections) ...s.blocks];

void expectAll(String text, List<String> kept, List<String> dropped) {
  for (final k in kept) {
    expect(text, contains(k), reason: 'kept: $k');
  }
  for (final d in dropped) {
    expect(text, isNot(contains(d)), reason: 'dropped: $d');
  }
}

void main() {
  test('legacy Greek pages override misleading language tags and strip reading noise', () {
    for (final name in ['greek.html', 'greek-windows-1253.html', 'greek-iso-8859-7.html']) {
      final bytes = File('test/fixtures/articles/$name').readAsBytesSync();
      final page = decodeBytes(bytes, markup: true);
      final article = extractArticle(page, url: Uri.parse('https://example.org/article'));
      expect(article.language, 'el');
      expect(article.text, contains('Οι κάτοικοι της γειτονιάς'));
      expect(article.text, isNot(contains('Δείτε επίσης')));
      expect(article.text, isNot(contains('Σχετικά άρθρα')));
      expect(bookOf(article).metadata.language, 'el');
    }
  });

  test('canonical links, schema word counts and lazy images survive extraction', () {
    final page = File('test/fixtures/articles/english.html').readAsStringSync()
        .replaceFirst('Volunteers', 'Volun­teers')
        .replaceFirst('Residents', 'Resi​dents');
    final article = extractArticle(page, url: Uri.parse('https://example.org/share'), includeImages: true);
    expect(article.url.path, '/article');
    expect(article.expectedWords, 450);
    expect(article.suspicious, isTrue);
    expect(article.text, contains('Volunteers'));
    expect(article.text, contains('Residents'));
    expect(article.text, isNot(contains('Read more')));
    expect(article.images.values, [Uri.parse('https://example.org/garden.png')]);
    expect(spoken(bookOf(article)), isNot(contains('Photograph by')));
  });

  test('an article set out in several like blocks is read from its first one', () {
    String words(String about, int n) => List.filled(n, 'The story of $about goes on for a good while longer here.').join(' ');
    String piece(String about, int n) => '<div class="grid"><div class="grid-item"><div class="body"><div class="body-inner">'
        '<p>${words(about, n)}</p><p>${words('$about again', n)}</p></div></div></div>'
        '<div class="grid-side"><div class="advert"><p>Buy a better mattress today, only while the stock lasts.</p></div></div></div>';
    final page = '<html><head><title>Pieces</title></head><body><main><header><h1>Pieces</h1></header><div class="chunks">'
        '${piece('the beginning', 3)}${piece('the middle', 9)}${piece('the ending', 3)}</div>'
        '<div class="about"><div><div><div><p>The writer of this page has won prizes for other pages.</p></div></div></div></div>'
        '</main></body></html>';
    final a = extractArticle(page, url: Uri.parse('https://example.org/pieces'));
    expect(a.text, startsWith('The story of the beginning goes on'));
    expectAll(a.text, ['the middle again', 'the ending again'], ['mattress', 'won prizes']);
  });

  // Each of these lost some or all of an article on a real site.
  group('an article laid out in its own way is read whole:', () {
    final url = Uri.parse('https://example.org/story');
    String para(String name) =>
        '<p>$name begins here. ${List.filled(4, 'The garden opens at noon and neighbours share vegetables with one another.').join(' ')}</p>';
    Article read(String body, {String head = '', bool pictures = false}) => extractArticle(
        '<html><head><title>Garden</title>$head</head><body>$body</body></html>', url: url, includeImages: pictures);
    void whole(Article a, List<String> names) {
      for (final n in names) {
        expect(a.text, contains('$n begins here'));
      }
    }

    test('named for the adverts put in it', () {
      final a = read('<aside>${para('Other')}</aside><div class="content-body inline-promos" itemprop="articleBody">'
          '${para('One')}${para('Two')}${para('Three')}</div><div class="bio"><p>Jo Roe teaches gardening at a college.</p></div>');
      whole(a, ['One', 'Two', 'Three']);
      expect(a.text, isNot(contains('Other')));
    });

    test('in numbered blocks', () {
      String block(int i, String s) => '<div><div class="part html_$i">$s</div></div>';
      whole(read('<div id="all">${block(0, para('One'))}${block(1, para('Two') + para('Three'))}${block(2, para('Four'))}</div>'),
          ['One', 'Two', 'Three', 'Four']);
    });

    test('with each paragraph in a bare box of its own', () {
      String box(String s) => '<div class="text-block"><div class="left"></div><div class="centre"><div>$s</div></div></div>';
      final names = ['One', 'Two', 'Three', 'Four', 'Five', 'Six'];
      whole(read('<div id="all">${names.map((n) => box(para(n))).join()}</div>'), names);
    });

    test('with a paragraph that is mostly links, and the heading over it', () {
      final a = read('<article>${para('One')}<h2>Why sell it?</h2>'
          '<p>Last week I found <a href="/a">the page of a consultant who had once worked for the firm in question</a>, who has since '
          '<a href="/b">left it for another that few people have heard of</a>.</p>'
          '<h2>What next?</h2>${para('Two')}<p>Read more: <a href="/c">Another story altogether from this site</a></p></article>');
      expect(a.text, contains('Last week I found'));
      expect(a.html, contains('Why sell it?'));
      expect(a.text, isNot(contains('Another story')));
    });

    test('with a picture whose address is badly written', () {
      final a = read('<article>${para('One')}${para('Two')}${para('Three')}<img src="/caf%E9%.jpg">${para('Four')}</article>',
          head: '<meta property="og:image" content="/caf%E9-large.jpg">', pictures: true);
      whole(a, ['One', 'Four']);
      expect(a.images, isNotEmpty);
    });

    test('in blocks whose names mean something else elsewhere', () {
      final body = [for (final n in ['One', 'Two', 'Three', 'Four']) para(n)].join();
      const beside = '<div class="sidebar"><p>Our picks for the week, chosen by hand for you.</p></div>';
      for (final page in [
        // Elementor's.
        '<div class="elementor-element elementor-widget elementor-widget-theme-post-content">'
            '<div class="elementor-widget-container">$body</div></div>',
        '<div class="content-sidebar-wrap"><main>$body</main>$beside</div>',
        '<article class="newsletter-post post">$body</article>',
        '<article class="node node--promoted">$body</article>',
        '<header class="rich-text">$body</header>',
        [for (final n in ['One', 'Two', 'Three', 'Four']) '<div class="articleWidgetHTML_root">${para(n)}</div>'].join(),
      ]) {
        final a = read('<div id="page">$page</div>');
        whole(a, ['One', 'Two', 'Three', 'Four']);
        expect(a.text, isNot(contains('Our picks')), reason: page.substring(0, 40));
      }
    });

    test('without what the site asks of its readers between the paragraphs', () {
      const asks = [
        '<p>Get our flagship newsletter with all the headlines you need to start the day. <a href="/n">Sign up here</a>.</p>',
        '<p>If you enjoyed this article, please consider subscribing. Our journalism depends on your support.</p>',
        '<p>Thank you for reading Chartbook. It takes work, kept up by paying supporters.</p>',
        '<div>Get your news from a source not owned by oligarchs. <a href="/n">Sign up for the free Planet Daily</a>.</div>',
        '<div class="box"><h2>Join our civilised publication.</h2><p>Challenge the consensus.</p><div>Subscribe Now</div></div>',
        '<div><a href="/g">Add as Preferred Source</a> <span>Click to tell Google to put us first.</span></div>',
        '<div>Ανακαλύψτε περισσότερα άρθρα στα αποτελέσματα αναζήτησης</div>',
        '<div>Προσθήκη του efsyn.gr στην Google</div>',
        '<p>Ακολουθήστε το Reader στα Google News για να είστε πάντα ενημερωμένοι για τα νέα.</p>',
        '<a href="/g"><span>Κάντε TO BHMA προτιμώμενη πηγή</span></a>',
      ];
      for (final ask in asks) {
        final a = read('<article>${para('One')}${para('Two')}$ask${para('Three')}${para('Four')}</article>');
        whole(a, ['One', 'Two', 'Three', 'Four']);
        expect(
            a.text,
            isNot(matches(RegExp('newsletter|subscrib|Chartbook|oligarchs|civilised|consensus|Google|Ανακαλύψτε|BHMA',
                caseSensitive: false))),
            reason: ask);
      }
    });

    test('and with sentences that only speak of such things', () {
      const says = [
        '<p>If you liked the first book, the second is the better one, and it asks more of you.</p>',
        '<p>Follow the river on foot and you reach the mill by noon.</p>',
        '<p>Thank you for reading this far, she wrote to him, and I am sorry for the length of it.</p>',
        '<p>Get the newsletter out by Friday, the editor told them, or there will be no paper at all.</p>',
        '<p>Sign in</p>',
        '<p>Ακολουθήστε το μονοπάτι ως το ποτάμι και θα βρείτε τον παλιό μύλο.</p>',
      ];
      for (final said in says) {
        final a = read('<article>${para('One')}${para('Two')}$said${para('Three')}${para('Four')}</article>');
        expect(a.text, contains(said.substring(3, said.length - 4)));
      }
    });

    test('and not what readers wrote under it, longer than it', () {
      final a = read('<div id="page"><div class="post">${para('One')}${para('Two')}</div>'
          '<div class="comments"><div class="thread">${[for (var i = 0; i < 12; i++) para('Reader $i')].join()}</div></div></div>');
      whole(a, ['One', 'Two']);
      expect(a.text, isNot(contains('Reader 3')));
    });

    test('with only line breaks between its paragraphs', () {
      final lines = [for (final n in ['One', 'Two', 'Three']) '$n goes on for long enough to be told from a line of the menu. ' * 4];
      final a = read('<div class="text">${lines.join('<br><br>')}<div class="slot"></div></div>'
          '<div class="more"><p>A few words on another story here.</p></div>');
      expect([for (final l in a.text.split('\n')) l.split(' ').first], ['One', 'Two', 'Three']);
      expect(a.text, isNot(contains('another story')));
    });

    test('with parts a script puts in their place', () {
      final a = read('<article>${para('One')}<template id="B:1"></template>${para('Three')}</article>'
          '<div hidden id="S:1">${para('Two')}</div><div hidden>${para('Secret')}</div>');
      whole(a, ['One', 'Two', 'Three']);
      expect(a.text.indexOf('Two'), lessThan(a.text.indexOf('Three')));
      expect(a.text, isNot(contains('Secret')));
    });

    test('once, when the page has it for phones and for wide screens', () {
      final body = [for (final n in ['One', 'Two', 'Three']) para(n)].join();
      final a = read('<div><div class="wide"><div><div><div>$body</div></div></div></div>'
          '<section class="small"><div><div><div><div>$body</div></div></div></div></section></div>');
      whole(a, ['One', 'Three']);
      expect('One'.allMatches(a.text).length, 'One'.allMatches(read('<div>$body</div>').text).length);
    });

    test('with lines in bold for headings', () {
      final a = read('<article>${para('One')}<p><strong>The first year</strong></p>${para('Two')}'
          '<p><b>What came after?</b></p>${para('Three')}<p><strong>This is a whole sentence in bold.</strong></p>${para('Four')}</article>');
      expect(RegExp('<h2[^>]*>').allMatches(a.html), hasLength(2));
      expect(a.html, matches(RegExp('<h2[^>]*>The first year</h2>')));
      // One short sentence is enough after it; the same in words pasted, under their title.
      final short = '<p><b>How we raise it</b></p><p>It starts with us.</p>${para('Two')}<p><b>What came after?</b></p>${para('Three')}';
      expect(RegExp('<h2[^>]*>').allMatches(read('<article>${para('One')}$short</article>').html), hasLength(2));
      final pasted = pastedDocument('<h1>Garden</h1>${para('One')}$short', 'Garden');
      expect((pasted.changed, RegExp('<h2[^>]*>').allMatches(pasted.html).length), (true, 2));
      // Not among a page's own headings, where they are something less.
      final among = '${para('One')}<p><b>In short</b></p>${para('Two')}<h3>The year</h3>${para('Three')}<p><b>In full</b></p>${para('Four')}';
      expect(read('<article>$among</article>').html, isNot(contains('<h2')));
      // Nor the questions of an interview, where a few would pass for one.
      final asked = [
        for (final (i, q) in ['What do you mean by this?', 'And that is your claim.', 'So it is a path to truth.', 'I see.', 'Rather like a ritual?'].indexed)
          '<p><b>$q</b></p>${para('Answer $i')}',
      ].join();
      expect(read('<article>${para('One')}$asked</article>').html, isNot(contains('<h2')));
      // Nor what stands under a heading, which stays.
      final list = [for (final n in ['One', 'Two', 'Three']) '<h3>Book $n</h3><p><b>What it is about</b></p>${para(n)}'].join();
      expect(RegExp('<h3[^>]*>').allMatches(read('<article>$list</article>').html), hasLength(3));
      // One alone may be anything.
      expect(read('<article>${para('One')}<p><b>A notice</b></p>${para('Two')}</article>').html, isNot(contains('<h2')));
    });
  });

  group('what a page shows and links to', () {
    final words = List.filled(12, 'The garden opens at noon and neighbours share vegetables with one another.').join(' ');
    List<Block> read(String body, {String head = ''}) => blocksFromHtml(
        extractArticle('<html><head><title>Garden</title>$head</head><body><article><p>$words</p>$body<p>$words</p></article></body></html>',
                url: Uri.parse('https://example.org/story/'), includeImages: true)
            .html,
        href: 'a.xhtml');
    List<(String, String)> linksOf(Iterable<Block> blocks) => [
          for (final b in blocks)
            for (final l in b.links) (b.text.substring(l.start, l.end), l.href),
        ];
    List<String> captions(Iterable<Block> blocks) =>
        [for (final b in blocks) if (b.role == BlockRole.caption && !b.text.startsWith('From ')) b.text];

    test('links keep their addresses, whole', () {
      final blocks = read('<p>In a <a href="https://other.example/essay?a=1&amp;b=2">recent essay</a> and '
          '<a href="/older">an older one</a>, he wrote to <a href="mailto:me@example.org">me</a> about it.</p>');
      expect(linksOf(blocks), [
        ('recent essay', 'https://other.example/essay?a=1&b=2'),
        ('an older one', 'https://example.org/older'),
      ]);
      expect(blocks.map((b) => b.text), contains('In a recent essay and an older one, he wrote to me about it.'));
    });

    test('a video from elsewhere is its picture and where it is', () {
      final blocks = read('<div class="social-embed"><iframe title="The garden at noon - YouTube" '
          'src="https://www.youtube.com/embed/abcdefghijk?feature=oembed"></iframe></div>');
      const to = 'https://www.youtube.com/watch?v=abcdefghijk';
      final picture = blocks.firstWhere((b) => b.role == BlockRole.figure);
      expect(picture.links.single.href, to);
      expect(captions(blocks), ['Video on YouTube: The garden at noon']);
      expect(linksOf(blocks.where((b) => b.role == BlockRole.caption)), [('Video on YouTube: The garden at noon', to)]);
    });

    test('so are those kept back until they are wanted, and posts', () {
      expect(linksOf(read('<iframe src="about:blank" data-src-cmplz="https://player.vimeo.com/video/12345"></iframe>')),
          [('Video on Vimeo', 'https://vimeo.com/12345')]);
      expect(
          linksOf(read('<blockquote class="instagram-media" data-instgrm-permalink="https://www.instagram.com/reel/Ab_c1/?x=1">'
              '<a href="https://www.instagram.com/reel/Ab_c1/">View this post on Instagram</a></blockquote>')),
          [('Video on Instagram', 'https://www.instagram.com/reel/Ab_c1/')]);
      expect(linksOf(read('<p>https://youtu.be/abcdefghijk</p>')).last.$2, 'https://www.youtube.com/watch?v=abcdefghijk');
      expect(linksOf(read('<video controls poster="/p.jpg"><source src="/clip.mp4"></video>')),
          [('', 'https://example.org/clip.mp4'), ('Video', 'https://example.org/clip.mp4')]);
    });

    test('not one in a box over the page, an advert, or a frame that is no video', () {
      for (final body in [
        '<div id="pop-content"><iframe src="https://www.youtube.com/embed/abcdefghijk"></iframe></div>',
        '<div class="sidebar"><iframe src="https://www.youtube.com/embed/abcdefghijk"></iframe></div>',
        '<iframe src="https://ads.example/frame"></iframe>',
        '<video autoplay loop muted src="/moving.mp4"></video>',
      ]) {
        expect(linksOf(read(body)), isEmpty, reason: body);
      }
    });

    test('a picture’s words are its caption, however the page marks them', () {
      for (final (body, caption) in [
        ('<figure><img src="/a.jpg"><figcaption><p>The gate.</p><span>Photo: A. Smith</span></figcaption></figure>', 'The gate. Photo: A. Smith'),
        ('<div class="wp-caption"><img src="/a.jpg"><p class="wp-caption-text">The gate at noon.</p></div>', 'The gate at noon.'),
        ('<p><img src="/a.jpg"></p><p><em>The gate at noon, from the road.</em></p>', 'The gate at noon, from the road.'),
        ('<img src="/a.jpg"><p>Φωτογραφία: Α. Παπαδάκη</p>', 'Φωτογραφία: Α. Παπαδάκη'),
        ('<img src="/a.jpg"><div class="media-label">The gate, long closed</div>', 'The gate, long closed'),
        ('<div class="lead"><img src="/a.jpg"></div><div class="lezanta">Η πύλη</div>', 'Η πύλη'),
      ]) {
        final blocks = read(body);
        expect(captions(blocks), [caption], reason: body);
        expect(blocks.where((b) => b.role == BlockRole.figure), hasLength(1), reason: body);
        final book = ReadingLayout.build(Book(
          id: 'b',
          metadata: const BookMetadata(title: 'Garden'),
          sections: [Section(id: 's', index: 0, title: 'Garden', blocks: blocks)],
          toc: const [],
          source: SourceKind.epub,
        ));
        expect(book.units.map((u) => u.text).join(' '), isNot(contains(caption)), reason: 'not read out');
      }
    });

    test('but not words of the text beside a picture', () {
      final blocks = read('<img src="/a.jpg"><p>Images of the garden were everywhere that year, and people came to see it.</p>'
          '<p><em>This piece was first printed in the spring, in a paper that is gone.</em></p>');
      expect(captions(blocks), isEmpty);
    });

    List<(BlockRole, String)> between(String body) => [
          for (final b in read(body))
            if (b.role != BlockRole.heading && !b.text.startsWith('From ') && !b.text.startsWith('The garden opens')) (b.role, b.text),
        ];

    test('nor is a line that credits a picture read out, wherever it stands', () {
      for (final line in ['Lead image: Danny Liao / Shutterstock', 'All images © Ilsa Wynne', 'Πηγή: AFP']) {
        expect(between('<p>$line</p>'), [(BlockRole.caption, line)], reason: line);
      }
      const words = 'Images of the garden were everywhere that year.';
      expect(between('<p>$words</p>'), [(BlockRole.paragraph, words)]);
    });

    test('a picture that says only the name of its file says nothing', () {
      String alt(String said) =>
          read('<p><img src="/a.jpg" alt="$said"></p>').firstWhere((b) => b.role == BlockRole.figure).text;
      expect(alt('οι-χαμένες-κιλοβατώρες-κοστίζουν-400-εκα-564660109'), '');
      expect(alt('IMG_2041'), '');
      expect(alt('harbour.jpg'), '');
      expect(alt('Harbour'), 'Harbour');
      expect(alt('State-of-the-art kilns'), 'State-of-the-art kilns');
      expect(alt('Jean-Paul Sartre'), 'Jean-Paul Sartre');
    });

    test('a notice to those who print goes, and leaves its picture', () {
      final blocks = read('<div class="wrap"><img src="/a.jpg" alt="The gate."><span>Scroll through the whole page to download all images before printing.</span></div>');
      expect(blocks.where((b) => b.role == BlockRole.figure), hasLength(1));
      expect(blocks.where((b) => b.text.contains('before printing')), isEmpty);
    });

    test('a note kept inside a sentence is shown after its paragraph', () {
      const said = 'By then she was no longer president of the union.1 She writes about it often.';
      const note = 'Annie Levin, “The Rise and Fall,” June 4 2026.';
      for (final inside in [
        '<sup class="modern-footnotes-footnote"><a href="javascript:void(0)">1</a></sup><span role="tooltip" class="modern-footnotes-footnote__note">$note</span>',
        '<span class="inline-footnote">1<span class="footnoteContent" style="display:none;">$note</span></span>',
        '<a class="footnote" href="#footnote-list-1">1</a><span class="d-none footnote-full">$note</span>',
      ]) {
        final body = '<p>${said.replaceFirst('union.1', 'union.$inside')}</p>';
        expect(between(body), [(BlockRole.paragraph, said), (BlockRole.footnote, '1 $note')], reason: inside);
        final page = read(body).firstWhere((b) => b.text == said);
        final [silent] = [for (final s in page.sentences) ...s.silent];
        expect(page.text.substring(silent.start, silent.end), '1', reason: 'its mark is not said');
      }
      const word = 'The <span class="tooltip">gross domestic product<span class="tooltiptext">All that a country makes in a year.</span></span> grew.';
      expect(between('<p>$word</p>').first.$2, startsWith('The gross domestic product'), reason: 'a word with its meaning is no note');
    });

    test('an address written out is a link, without the full stop after it', () {
      List<(String, String)> links(String body) =>
          linksOf(read(body)).where((l) => !l.$2.endsWith('example.org/story/')).toList();
      const jacobin = 'https://jacobin.example/2026/06/smalls-celebrity';
      expect(links('<p>She said so.<sup>1</sup><span role="tooltip" class="footnote__note">Annie Levin, Jacobin, $jacobin.</span> It was read by many.</p>'),
          [(jacobin, jacobin)]);
      const wiki = 'https://en.wikipedia.example/wiki/Garden_(film)';
      expect(links('<p>The film (see $wiki) and the book (at https://a.example/b) are both about it.</p>'),
          [(wiki, wiki), ('https://a.example/b', 'https://a.example/b')]);
      // One that is a link already is left as it is.
      expect(links('<p>It is all at <a href="https://b.example/x">https://b.example</a> for you.</p>'), [('https://b.example', 'https://b.example/x')]);
    });

    test('a sentence set large beside the text is not said twice', () {
      const quote = 'Evolution has entangled this form of computation with feeling';
      const whole = '<p>Yet interference alone is not enough for a mind like ours. $quote, and it cannot now be pulled apart from it by anybody.</p>';
      for (final large in ['<p class="pullquote">$quote</p>', '<blockquote><p>“$quote”</p></blockquote>']) {
        expect(between('$large$whole').where((b) => b.$2.contains('Evolution has')), hasLength(1), reason: large);
      }
      expect(between('$whole<ul><div><p>„$quote“</p></div></ul>').where((b) => b.$2.contains('Evolution has')), hasLength(2), reason: 'a list');
      // One that is led up to, one the text quotes, and one the writer says twice, stay.
      for (final kept in [
        '<p>He wrote:</p><blockquote><p>$quote.</p></blockquote>$whole',
        '<blockquote><p>$quote.</p></blockquote>${whole.replaceFirst(quote, '“$quote”')}',
        '<p>$quote.</p>$whole',
      ]) {
        expect(between(kept).where((b) => b.$2.contains('Evolution has')), hasLength(2), reason: kept);
      }
    });

    test('who a post is by is shown as a caption, and its own short address goes', () {
      expect(
          between('<blockquote class="twitter-tweet"><p>The gate is open again. <a href="https://t.co/AbC1">pic.twitter.com/AbC1</a></p>'
              '&mdash; Garden News (@gardennews) <a href="https://twitter.com/gardennews/status/1">December 23, 2026</a></blockquote>'),
          [(BlockRole.quote, 'The gate is open again.'), (BlockRole.caption, '— Garden News (@gardennews) December 23, 2026')]);
    });

    test('a name with a link written into it is the name', () {
      final a = extractArticle(
          '<html><head><title>Garden</title><script type="application/ld+json">{"@type":"NewsArticle","author":{"@type":"Person",'
          '"name":"\\u003Ca href=\\u0022/authors/1\\u0022\\u003EΑυγή Newsroom\\u003C/a\\u003E"}}</script></head>'
          '<body><article><p>$words</p><p>$words</p></article></body></html>',
          url: Uri.parse('https://example.org/story/'));
      expect(a.byline, 'Αυγή Newsroom');
    });

    test('and the name asked of someone commenting is not the author', () {
      final a = extractArticle(
          '<html><head><title>Garden</title></head><body><article><p>$words</p><p>$words</p></article>'
          '<div id="respond"><form><p class="comment-form-author"><label>Name *</label></p></form></div></body></html>',
          url: Uri.parse('https://example.org/story/'));
      expect(a.byline, isNull);
    });
  });

  test('other pictures of the page stand by for the first', () {
    final body = List.filled(12, 'The garden opens at noon and neighbours share vegetables with one another.').join(' ');
    final url = Uri.parse('https://example.org/story');
    Article read(String head, String over) => extractArticle(
        '<html><head><title>Garden</title>$head</head><body><nav><img src="/menu.jpg" width="900"></nav>$over'
        '<a href="/other"><img src="/teaser.jpg" width="900"></a><article><p>$body</p><p>$body</p></article></body></html>',
        url: url, includeImages: true);
    const hero = '<div class="top"><img src="/hero.jpg" width="1200"></div>';
    final shared = read('<meta property="og:image" content="/a.jpg"><meta name="twitter:image" content="/b.jpg">', hero);
    expect(shared.images.values, [Uri.parse('https://example.org/a.jpg')]);
    expect(shared.spare.map((u) => u.path), ['/b.jpg', '/hero.jpg']);
    // None to be shared with, or only the site's logo: the large one it shows.
    expect(read('', hero).images.values.single.path, '/hero.jpg');
    expect(read('<meta property="og:image" content="/site-logo.png">', hero).images.values.single.path, '/hero.jpg');
    expect(read('', '').images, isEmpty, reason: 'the menu’s, and another article’s');
    // The one shared is the photographer's own file: as the page shows it,
    // before any other.
    final large = read('<meta property="og:image" content="/fire.jpg"><meta name="twitter:image" content="/b.jpg">',
        '<img src="/fire.jpg?w=100" srcset="/fire.jpg?w=100 100w, /fire.jpg?w=1024 1024w">');
    expect(large.images.values, [Uri.parse('https://example.org/fire.jpg')]);
    expect(large.spare.map((u) => '$u'), ['https://example.org/fire.jpg?w=1024', 'https://example.org/b.jpg']);
  });

  test('a page that stops short for those who do not subscribe is said to be an excerpt', () {
    final body = '<p>${List.filled(60, 'The garden opens at noon and neighbours share vegetables with one another.').join(' ')}</p>';
    Article read(String after) => extractArticle(
        '<html><head><title>Garden</title></head><body><article>$body</article>$after</body></html>',
        url: Uri.parse('https://example.org/story'));
    expect(read('<div><h3>Want to continue reading?</h3><p>See our plans.</p></div>').suspicious, isTrue);
    expect(read('<div><p>This article is for subscribers only.</p></div>').suspicious, isTrue);
    expect(read('<footer><p>Already a subscriber? Subscribe to our newsletter.</p></footer>').suspicious, isFalse);
  });

  test('of three readings, the one the others bear out is taken', () {
    Article of(String word, int words) => extractArticle(
          '<html><head><title>Rice</title></head><body><article><p>${[for (var i = 0; i < words; i++) '$word$i'].join(' ')}.</p></article></body></html>',
          url: Uri.parse('https://example.com/rice'),
        );
    final right = of('rice', 400), nearly = of('rice', 395), wrong = of('menu', 900), part = of('rice', 60);
    expect(agreedArticle(right, [nearly, wrong]), same(right));
    expect(agreedArticle(nearly, [right, right]), same(nearly), reason: 'as good as the others: ours');
    expect(agreedArticle(wrong, [right, nearly]), isNot(same(wrong)));
    expect(agreedArticle(right, [wrong, nearly]), same(right));
    expect(agreedArticle(part, [right, nearly]), isNot(same(part)));
    expect(agreedArticle(right, [part, of('rice', 60)]), same(right), reason: 'both stopped at the first paragraph');
    // With fewer than three, as with two.
    expect(agreedArticle(right, [nearly]), same(right));
    expect(agreedArticle(right, const []), same(right));
    expect(agreedArticle(null, [part, right]), same(right));
    expect(agreedArticle(null, const []), isNull);
  });

  test('a second reading is taken only where the first missed much', () {
    Article of(int words) => extractArticle(
        pageWithArticle('<html lang="en"><head><title>Garden</title></head><body></body></html>', '<p>${List.filled(words, 'garden').join(' ')}.</p>'),
        url: Uri.parse('https://example.org/story'));
    final short = of(300), little = of(380), full = of(900);
    expect(full.title, 'Garden');
    expect(full.language, 'en');
    expect(fullerArticle(short, full), same(full));
    expect(fullerArticle(short, little), same(short));
    expect(fullerArticle(full, short), same(full));
    expect(fullerArticle(short, null), same(short));
    expect(fullerArticle(null, full), same(full));
    // A short article, and a long list of the site's other ones.
    final brief = extractArticle(
      '<html><head><title>Rice</title></head><body><article><p>${[for (var i = 0; i < 130; i++) 'rice$i'].join(' ')}.</p></article></body></html>',
      url: Uri.parse('https://example.com/rice'),
    );
    expect(fullerArticle(brief, full), same(brief));
    expect(fullerArticle(null, of(60)), isNull);
  });

  test('a picture whose addresses hold commas is found, and the one over the text comes first', () {
    final body = List.filled(12, 'The garden opens at noon and neighbours share vegetables with one another.').join(' ');
    String page(String head, String img) => '<html><head><title>Garden</title>$head</head><body><article>'
        '<p>$body</p><p>$body</p>$img<p>$body</p></article></body></html>';
    final url = Uri.parse('https://example.org/story');
    const img = '<img src="https://img.example.org/w_100,c_limit/beds.jpg" srcset="https://img.example.org/w_320,c_limit/beds.jpg 320w, '
        'https://img.example.org/w_1024,c_limit/beds.jpg 1024w,https://img.example.org/w_2400,c_limit/beds.jpg 2400w">';
    final plain = extractArticle(page('', img), url: url, includeImages: true);
    expect(plain.images.values, [Uri.parse('https://img.example.org/w_1024,c_limit/beds.jpg')]);

    final lead = extractArticle(page('<meta property="og:image" content="/lead.jpg">', img), url: url, includeImages: true);
    expect(lead.images.values.first, Uri.parse('https://example.org/lead.jpg'));
    expect(lead.images, hasLength(2));
    expect(lead.html.indexOf('<img'), lessThan(lead.html.indexOf('The garden opens')));

    // The same picture at another size is not shown twice; a logo is no picture.
    final same = extractArticle(
        page('<meta property="og:image" content="https://img.example.org/w_1280,c_fill/beds.jpg">', img), url: url, includeImages: true);
    expect(same.images, hasLength(1));
    final logo = extractArticle(page('<meta property="og:image" content="/site-logo.png">', ''), url: url, includeImages: true);
    expect(logo.images, isEmpty);
    expect(extractArticle(page('<meta property="og:image" content="/lead.jpg">', ''), url: url).images, isEmpty,
        reason: 'pictures not asked for');
  });

  test("the writer's face, the site's signs and the line with the date are no part of it", () {
    final body = List.filled(12, 'The garden opens at noon and neighbours share vegetables with one another.').join(' ');
    Article read(String over, {String under = ''}) => extractArticle(
        '<html><head><title>Garden</title><meta property="og:image" content="/garden.jpg"></head><body><article>$over'
        '<p>$body</p><p>$body</p>$under</article></body></html>',
        url: Uri.parse('https://example.org/story'), includeImages: true);
    const byline = '<a href="https://example.org/author/ada-field/" class="author"><img src="/ada.jpg?w=96" width="70" height="70"></a>'
        '<div class="who"><h5><a rel="author" href="/author/ada-field/">Ada Field</a></h5><h6>4 Dec 2025 - 12:03am 7 mins</h6></div>';
    final a = read(byline,
        under: '<div><a href="http://twitter.com/adafield"><img src="/wp-content/themes/T/x.png"><span>adafield</span></a></div>');
    expect(a.images.values.map((u) => u.path), ['/garden.jpg']);
    expect(a.text, isNot(contains('7 mins')));
    expect(a.text, isNot(contains('adafield')));
    for (final face in [
      '<img class="avatar photo" src="/ada.jpg">',
      '<div class="author-headshot"><img src="/ada.jpg" width="200"></div>',
      '<img src="https://secure.gravatar.com/avatar/0?s=96">',
      '<img src="/wp-content/uploads/2020/10/line-1024x39.png">',
    ]) {
      expect(read(face).images.values.map((u) => u.path), ['/garden.jpg'], reason: face);
    }
    // One large enough to be what the article is about stays, a portrait or not.
    final portrait = read('<img class="headshot" src="/ada-large.jpg" width="900">');
    expect(portrait.images.values.map((u) => u.path), ['/ada-large.jpg']);
    expect(portrait.spare.map((u) => u.path), ['/garden.jpg'], reason: 'it stands by');
    // Named in a sentence, an account is one of its words.
    expect(read('', under: '<p>Write to <a href="https://twitter.com/adafield">adafield</a> about it.</p>').text,
        contains('Write to adafield about it.'));
  });

  group('what stands in an article and is none of it, whatever its site calls it:', () {
    final body = List.filled(12, 'The garden opens at noon and neighbours share vegetables with one another.').join(' ');
    Article read(String inside, {int paragraphs = 3}) => extractArticle(
        '<html><head><title>Garden</title><meta property="og:image" content="/garden.jpg"></head><body><article><h1>Garden</h1>'
        '<div class="x1">${'<p>$body</p>' * paragraphs}$inside<p>The last of it is here.</p></div></article></body></html>',
        url: Uri.parse('https://example.org/story'), includeImages: true);
    String card(int i, {String says = 'A line that says what it is about.'}) =>
        '<div><h3><a href="/other-$i">Another story $i</a></h3><p>$says</p></div>';

    test('boxes of other stories, in any language', () {
      for (final box in [
        '<div class="x2"><h2>More to Explore</h2>${card(1)}</div>',
        '<section><h4>Περισσότερα για τον κήπο</h4>${card(1)}${card(2)}${card(3)}</section>',
        '<div>${card(1)}${card(2)}</div>',
        '<div><h5>Current Issue</h5><a href="/issue/9"><img src="/cover-9.jpg" width="300"></a></div>',
        '<section><h2>Recommended</h2><ul><li><a href="/other-1">Another story</a></li><li><a href="/other-2">A third one</a></li></ul></section>',
        '<div><h2><a href="https://example.org/donate?from=box">It is time to act</a></h2><p>$body</p></div>',
      ]) {
        final a = read(box);
        expect(a.text, read('').text, reason: box);
        expect(a.images.values.map((u) => u.path), ['/garden.jpg'], reason: box);
      }
    });

    test('an appeal for the site itself', () {
      Article from(String box) => extractArticle(
          '<html><head><title>Garden</title><meta property="og:site_name" content="The Pier"></head><body><article>'
          '<div class="x1">${'<p>$body</p>' * 3}$box<p>The last of it is here.</p></div></article></body></html>',
          url: Uri.parse('https://example.org/story'));
      const appeal = '<div><h5>Before you go</h5><p>We are paid for by you. Please make a one-time donation to The Pier today.</p></div>';
      expect(from(appeal).text, from('').text);
      expect(from('<section>$appeal<p>The gate was painted green.</p></section>').text, contains('painted green'));
      expect(from('<div><h5>Who paid</h5><p>The council made a one-time donation to The Pier, and nobody knew of it.</p></div>').text,
          contains('nobody knew'));
    });

    test('but not a part of the article, nor a page that is a list of stories', () {
      for (final (part, says) in [
        ('<section><h2>What grows there</h2><p>Beans, and <a href="/peas">peas</a>, and a little corn.</p></section>', 'What grows there'),
        ('<div><h3>How it began</h3><img src="/first.jpg" width="900"><p>With one bed.</p></div>', 'How it began'),
        ('<div><h2><a href="/beans">On beans</a></h2><p>$body</p></div>', 'On beans'),
      ]) {
        expect(read(part).text, contains(says));
      }
      final list = read('<div>${[for (var i = 0; i < 9; i++) card(i, says: 'It is about bed $i of the garden, and what grew in it this summer.')].join()}</div>',
          paragraphs: 1);
      expect(list.text, contains('Another story 8'));
    });

    test('words only a screen reader is to say', () {
      expect(read('<h3 class="invis">Article body copy</h3>').text, read('').text);
      final link = read('<p>It was in <a href="https://post.example/a">The Post<span class="visually-hidden">, external</span></a>, which first said so.</p>');
      expect(link.text, contains('It was in The Post, which first said so.'));
      // Unless they stand for what is drawn beside them.
      final capital = read('<p><span aria-hidden="true">O</span><span class="sr-only">Once</span> there was only a field.</p>');
      expect(capital.text, contains('Once there was only a field.'));
    });

    test('its date, as it opens, but not the days of a diary', () {
      Article dated(String over, [String under = '']) => extractArticle(
          '<html><head><title>Garden</title></head><body><article>$over<p>$body</p><p>$body</p>$under</article></body></html>',
          url: Uri.parse('https://example.org/story'));
      for (final date in ['December 22, 2026', '23 December 2026, 02:16 GMT', 'Τετάρτη, 23 Δεκεμβρίου 2026', '22.12.2026']) {
        expect(dated('<h6>$date</h6>').text, dated('').text, reason: date);
        expect(dated('<div>$date</div>').text, dated('').text, reason: date);
      }
      expect(dated('<h2>May 1968</h2>').text, contains('May 1968'));
      final diary = dated('<h2>3 March 2020</h2>', '<h2>4 March 2020</h2><p>$body</p>');
      expect(diary.text, allOf(contains('3 March 2020'), contains('4 March 2020')));
    });

    test('emoji drawn as pictures are the signs they are, and no picture of it', () {
      final a = extractArticle(
          '<html><head><title>Garden</title><meta property="og:image" content="/garden.jpg"></head><body><article>'
          '<p><img src="https://cdn.example/emoji/1f33d.png" alt="🌽" width="16" height="16">Corn is in. $body</p><p>$body</p></article></body></html>',
          url: Uri.parse('https://example.org/story'), includeImages: true);
      expect(a.images.values.map((u) => u.path), ['/garden.jpg']);
      expect(a.text, startsWith('🌽Corn is in.'));
    });

    test('a passage set as a heading is a paragraph', () {
      final a = read('<h2>$body</h2>');
      expect(a.html, isNot(contains('<h2')));
      expect(a.text, contains(body));
    });
  });

  test("a title is without its site's name, a part of the site beside it or not", () {
    String title(String said) => extractArticle(
          '<html><head><title>$said</title><meta property="og:site_name" content="The Pier"></head><body><article>'
          '${'<p>The harbour garden opened in spring, and its first visitors came by boat from the islands.</p>' * 20}'
          '</article></body></html>',
          url: Uri.parse('https://pier.example/garden'),
        ).title;
    expect(title('What the garden says about us | The Pier'), 'What the garden says about us');
    expect(title('What the garden says about us | The Pier Essays'), 'What the garden says about us');
    expect(title('What the garden says about us - Opinion &amp; Ideas The Pier'), 'What the garden says about us - Opinion & Ideas The Pier');
    expect(title('What the garden says about us – Books The Pier'), 'What the garden says about us');
    // The same words in a title of its own.
    expect(title('A summer by the sea - The Pier is closed'), 'A summer by the sea - The Pier is closed');
    expect(title('A summer by the sea: The Pier Essays'), 'A summer by the sea: The Pier Essays');
  });

  group('what its writer set apart stays so, in our own plain way:', () {
    final article = extractArticle(millsPage, url: Uri.parse('https://almanac.example/mills'));
    final book = parseTextString(article.html, id: 'mills', filename: 'mills.html', kind: SourceKind.html);
    final blocks = [for (final s in book.sections) ...s.blocks];
    Block of(String start) => blocks.firstWhere((b) => b.text.startsWith(start));

    test('lists have their points, their numbers and their lists within', () {
      expect(of('The sails face').look.mark, String.fromCharCode(0x2022));
      expect([for (final b in blocks) if (b.look.mark?.endsWith('.') ?? false) b.look.mark], ['1.', '2.', '3.', '4.']);
      expect(of('full cloth for').look.depth, 2);
      expect(of('filled the hopper').look.depth, 1);
      expect(of('Low and even').text, 'Low and even: the grain is running and the gap is right.',
          reason: 'a space that stood alone in bold is still a space');
    });

    test('a quotation is one, and a sentence of the text in large letters is not there twice', () {
      expect([for (final b in blocks) if (b.look.quoted) b.text], [startsWith('When they whisper'), startsWith('I have run')]);
      expect(article.html.split('until the smith had time').length, 2);
    });

    test('a box has its name, which heads nothing else', () {
      final names = [for (final b in blocks) if (b.look.boxTitle) b];
      expect([for (final b in names) b.text], ['Definition', 'Key points', 'Did you know?']);
      expect([for (final b in names) b.role], everyElement(BlockRole.paragraph));
      expect(of('The sails face').look.box, names[1].look.box);
      expect(of('A mill left with').look.box, names[2].look.box);
      expect([for (final b in blocks) if (b.role == BlockRole.heading) b.text], [
        'How a windmill turns wind into flour',
        'From the sails to the stones',
        'What the miller heard',
        'How much flour a mill makes',
      ]);
      final note = of('Note: None');
      expect(note.look.box, greaterThan(0), reason: 'one that only its first word names');
      expect(note.look.boxTitle, isFalse);
      expect(of('The sails turn').look.box, 0);
    });

    test("a site's own box is none of the article, called so or not", () {
      expect(article.text, isNot(contains('newsletter')));
      expect(article.text, isNot(contains('More about mills')));
    });

    test('a table of data is shown, with its caption; one of links or too wide for a page is not', () {
      final table = blocks.singleWhere((b) => b.role == BlockRole.grid);
      expect(table.look.cells, [
        ['Wind', 'Sails', 'Sacks'],
        ['Breeze', 'Full cloth', '4'],
        ['Fresh wind', 'Half cloth', '11'],
        ['Gale', 'Bare frames', '9.5'],
      ]);
      expect(table.look.heads, 1);
      final after = blocks[blocks.indexOf(table) + 1];
      expect((after.role, after.text), (BlockRole.caption, 'Flour ground in a day, in sacks'));
      final spoken = flattenSpeakable(book).map((u) => u.text).join(' ');
      expect(spoken, isNot(contains('Half cloth')));
      expect(article.text, isNot(contains('Half cloth')), reason: 'nor is it counted with the words');
      expect(article.html, isNot(contains('Watermills of the north')));
      expect(article.html, isNot(contains('North')));
    });

    test("a source's number is seen and not said", () {
      final said = flattenSpeakable(book).firstWhere((u) => u.text.startsWith('The sails turn'));
      expect(said.text, endsWith('teeth.1'));
      expect(said.silent, hasLength(1));
    });

    test('a page laid out in boxes has none, and a part of an article called so is a part', () {
      String page(String body) => '<html><head><title>T</title></head><body><article>$body</article></body></html>';
      const words = 'The river falls four metres here, and three mills once stood on its left bank, one above the other.';
      final all = extractArticle(
        page([for (var i = 0; i < 6; i++) '<div class="text-box"><h2>Part $i</h2><p>$words Now $i.</p><p>$words Then $i.</p></div>'].join()),
        url: Uri.parse('https://a.example/x'),
      );
      expect(all.html, isNot(contains('data-box')));
      expect(all.html, contains('<h2>Part 3</h2>'));
      final part = extractArticle(
        page([
          for (final h in ['The river', 'The mills', 'Key takeaways']) '<section><h2>$h</h2><p>$words $h.</p><p>$words It is $h.</p></section>',
        ].join()),
        url: Uri.parse('https://a.example/y'),
      );
      expect(part.html, contains('<h2>Key takeaways</h2>'));
    });

    test('a box with nothing in its name is known by what it is called, among plain paragraphs', () {
      const words = 'The river falls four metres here, and three mills once stood on its left bank, one above the other.';
      final a = extractArticle(
        '<html lang="el"><head><title>T</title></head><body><article><p>$words</p><div class="x7f2"><p><b>Με μια ματιά</b></p>'
        '<ul><li>Τρεις μύλοι στην όχθη</li><li>Τέσσερα μέτρα πτώση</li></ul></div><p>Again: $words</p><p>And so on: $words</p></article></body></html>',
        url: Uri.parse('https://a.example/z'),
      );
      expect(a.html, contains('<p data-box-title="">Με μια ματιά</p>'));
    });
  });

  test('a site is called by its name, not by all it says of itself', () {
    String site(String head, String url) => extractArticle(
          '<html><head>$head</head><body><article><h1>The harbour garden</h1>'
          '${'<p>The harbour garden opened in spring, and its first visitors came by boat from the islands.</p>' * 20}'
          '</article></body></html>',
          url: Uri.parse(url),
        ).site;
    String named(String name) => '<title>The harbour garden</title><meta property="og:site_name" content="$name">';
    const page = 'https://www.harbourpress.gr/garden';
    expect(site(named('The Harbour Press - News, Analysis, Radio, Television'), page), 'The Harbour Press');
    expect(site(named('Harbour Press | Everything the harbour wants to know'), page), 'Harbour Press');
    // Its address says which of the two it is.
    expect(site(named('News - Harbour Press'), page), 'Harbour Press');
    // Two names, and nothing to tell one from the other: both stay.
    expect(site(named('Garden Quarterly - Island Editions'), page), 'Garden Quarterly - Island Editions');
    // Its titles end in its name, where it says only who is behind it.
    const publisher = '<script type="application/ld+json">{"@type":"Article","publisher":{"@type":"Organization","name":"Pier Foundation, Inc."}}</script>';
    expect(site('<title>The harbour garden - Harbourpedia</title>$publisher', 'https://en.harbourpedia.org/wiki/Garden'), 'Harbourpedia');
    expect(site('<title>The harbour garden</title>$publisher', 'https://en.harbourpedia.org/wiki/Garden'), 'Pier Foundation, Inc.');
    // A title loses the whole of it.
    final long = extractArticle(
      '<html><head><title>x</title><meta property="og:title" content="The harbour garden - The Harbour Press - News, Analysis, Radio">'
      '<meta property="og:site_name" content="The Harbour Press - News, Analysis, Radio"></head><body><article>'
      '${'<p>The harbour garden opened in spring, and its first visitors came by boat from the islands.</p>' * 20}</article></body></html>',
      url: Uri.parse(page),
    );
    expect((long.title, long.site), ('The harbour garden', 'The Harbour Press'));
    // One saved before, with no address to go by.
    expect(shortSiteName('The Harbour Press - News, Analysis, Radio, Television'), 'The Harbour Press');
    expect(shortSiteName('The New Yorker'), 'The New Yorker');
  });

  test('an opening that a page holds twice, as a preview and in full, is read once', () {
    String para(int i) => 'Paragraph $i says that the garden opens at noon, and that neighbours share vegetables with one another all summer.';
    Article read(String preview) => extractArticle(
        '<html><head><title>Garden</title></head><body><article><div id="preview">$preview</div>'
        '<div id="content">${[for (var i = 0; i < 8; i++) '<p>${para(i)}</p>'].join()}</div></article></body></html>',
        url: Uri.parse('https://example.org/story'));
    final once = read('').text;
    expect(read('<p>${para(0)}</p><p>${para(1)}</p>').text, once);
    expect(read('<p>${para(0)}</p><p>${para(1).substring(0, 60)}…</p>').text, once, reason: 'cut short');
    // Nor is a paragraph taken for a copy of the line in it.
    final spans = extractArticle(
        '<html><head><title>Garden</title></head><body><article>'
        '${[for (var i = 0; i < 8; i++) '<p><span>${para(i)}</span></p>'].join()}</article></body></html>',
        url: Uri.parse('https://example.org/story'));
    expect(spans.text, once);
  });

  test('a picture that opens larger when tapped is kept with its caption', () {
    final body = List.filled(12, 'The garden opens at noon and neighbours share vegetables with one another.').join(' ');
    String page(String more) => '<html><head><title>Garden</title></head><body><article><p>$body</p>$more<p>$body</p></article></body></html>';
    const figure = '<figure><button aria-label="Open larger"><span>Enlarge</span><picture><source srcset="/beds.webp 1200w">'
        '<img src="/beds.jpg" alt="Beds"></picture></button><figcaption>The beds in May.</figcaption></figure>';
    const small = '<button><img src="/play.png" width="24" height="24"> Play</button>'
        '<button><img src="/another-story.jpg" width="400"> Another story</button>'
        '<figure><button><img src="/zoom.png" width="16"></button><img src="/path.jpg" width="900"></figure>';
    List<String> kept(String more) => [
          for (final u in extractArticle(page(more), url: Uri.parse('https://example.org/story'), includeImages: true).images.values)
            u.path,
        ];
    expect(kept(figure), ['/beds.webp']);
    expect(kept(small), ['/path.jpg'], reason: 'what a button does is no picture of the article');
    final a = extractArticle(page(figure), url: Uri.parse('https://example.org/story'), includeImages: true);
    expect(a.html.indexOf('<img'), lessThan(a.html.indexOf('The beds in May.')));
    expect(a.text, isNot(contains('Enlarge')));
    final pasted = pastedDocument(page(figure.replaceAll('"/beds', '"https://example.org/beds')), 'Garden');
    expect(pasted.images.values.map((u) => u.path), ['/beds.jpg']);
  });

  test('a caption goes with a picture that cannot be had, and stays with one that can', () {
    final body = List.filled(12, 'The garden opens at noon and neighbours share vegetables with one another.').join(' ');
    String of(String figures) => extractArticle(
          '<html><head><title>Garden</title></head><body><article><p>$body</p>$figures<p>$body</p></article></body></html>',
          url: Uri.parse('https://example.org/story'),
          includeImages: true,
        ).html;
    const lost = '<figure><div><img src="data:image/gif;base64,R0lGOD" alt="Beds"></div><figcaption>The beds in May. Photo: Ada Field</figcaption></figure>';
    const spare = '<figure><img src="data:image/gif;base64,R0lGOD"><noscript><img src="/beds.jpg" width="900"></noscript><figcaption>The beds in June.</figcaption></figure>';
    expect(of(lost), isNot(contains('The beds in May')));
    expect(of(spare), contains('The beds in June'));
    expect(pastedDocument('<p>$body</p>$lost<p>$body</p>', 'Garden').html, isNot(contains('The beds in May')));
  });

  test("the site's icons, the largest first, drawings left out", () {
    final body = List.filled(12, 'The garden opens at noon and neighbours share vegetables.').join(' ');
    final a = extractArticle(
      '<html><head><title>Garden</title><link rel="icon" href="/i.svg" type="image/svg+xml"><link rel="icon" sizes="32x32" href="/32.png">'
      '<link rel="apple-touch-icon" href="/touch.png"></head><body><article><p>$body</p></article></body></html>',
      url: Uri.parse('https://example.org/story'),
    );
    expect([for (final i in a.icons) i.path], ['/touch.png', '/32.png', '/favicon.ico']);
  });

  group('an address pulled apart from its words', () {
    const page = 'https://example.com/2026/12/farming';

    test('goes from pasted words, and what it stood over is a heading', () {
      final got = withoutBareLinks('The end of one part.\n$page\nFrom Harvests to Bouillon\n“When a plan fails,” they said.');
      expect(got.text, 'The end of one part.\n\nFrom Harvests to Bouillon\n\n“When a plan fails,” they said.');
      expect(got.source, Uri.parse(page));
      final line = withoutBareLinks('One.\n\n$page From Harvests to Bouillon\n“When a plan fails,” they said.');
      expect(line.text, 'One.\n\nFrom Harvests to Bouillon\n\n“When a plan fails,” they said.');
    });

    test('one inside a sentence stays', () {
      const text = 'Read more at $page about this.\n$page is where it was printed.';
      expect(withoutBareLinks(text).text, text);
      expect(withoutBareLinks(text).source, isNull);
    });

    test('goes from words pasted with their look, whose pictures are named', () {
      final got = pastedDocument(
        '<p>Opening words of the piece.</p><p><a href="$page#part">$page</a> <b>From Harvests to Bouillon</b></p>'
        '<img src="https://img.example.com/a.jpg"><img src="data:image/png;base64,xx"><p>See $page for all of it.</p>',
        'Farming',
      );
      expect(got.source, Uri.parse(page));
      expect(got.changed, isTrue);
      expect(got.images.values, [Uri.parse('https://img.example.com/a.jpg')]);
      expect(got.html, contains('<b>From Harvests to Bouillon</b>'));
      expect(got.html, contains('<p>See <a href="$page">$page</a> for all of it.</p>'));
      expect(RegExp(RegExp.escape(page)).allMatches(got.html), hasLength(2), reason: 'the one in the sentence, and where it leads');
      expect(pastedDocument('<p>Only words, <i>some</i> slanted.</p>', 'W').changed, isFalse);
    });

    test('the page pasted words are from is told by what is sure only', () {
      Uri? from(String html) => pastedDocument(html, 'x').source;
      final words = '<p>${List.filled(40, 'Some words of it.').join(' ')}</p>';
      const story = 'https://www.example.com/2026/12/two-tales';
      final shared = Uri.encodeQueryComponent('$story?utm_source=x');
      expect(from('$words<a href="https://www.facebook.com/sharer/sharer.php?u=$shared">Share</a>'), Uri.parse(story));
      expect(from('<p>It ends.<a href="$story#n1">1</a></p>$words<p id="n1">A note.</p>'), Uri.parse(story));
      // One link into a page somewhere else, and a site's own pages.
      expect(from('$words<p>See <a href="https://en.wikipedia.org/wiki/Rice#History">rice</a>.</p>'), isNull);
      expect(from('$words<a href="https://www.example.com/privacy">Privacy</a><a href="https://www.example.com/#main">Skip</a>'), isNull);
      final other = Uri.encodeQueryComponent('https://www.example.com/another');
      expect(from('<a href="https://www.facebook.com/sharer/sharer.php?u=$shared">Share</a>$words'
          '<a href="https://www.facebook.com/sharer/sharer.php?u=$other">Share</a>'), isNull, reason: 'two, as likely');
    });

    test('a page pasted whole starts at its headline', () {
      final words = List.filled(40, 'Some words of it.').join(' ');
      const top = '<a href="#main">Skip to content</a><header><img src="https://example.com/logo.png"><p>Menu</p></header>';
      final got = pastedDocument(
          '$top<main><h1>Two Tales</h1><img src="https://example.com/lead.jpg"><p>$words</p></main>', 'Skip to content');
      expect(got.title, 'Two Tales');
      expect(got.images.values, [Uri.parse('https://example.com/lead.jpg')]);
      expect(got.html, isNot(contains('Skip to content')));
      expect(got.changed, isTrue);
      // A sentence over the headline is part of what was copied.
      final kept = pastedDocument('<p>My own note about why this is worth reading.</p><h1>Two Tales</h1><p>$words</p>', 'My note');
      expect(kept.title, 'My note');
      expect(kept.html, contains('My own note'));
      expect(pastedDocument('<p>Notes</p><h1>Two Tales</h1><p>Short.</p>', 'Notes').title, 'Notes');
    });
  });

  test('a site name with its own tagline is removed from the headline', () {
    final page = File('test/fixtures/articles/english.html').readAsStringSync()
        .replaceFirst('A garden for the neighbourhood"', 'A garden for the neighbourhood - Journal - Community News"')
        .replaceFirst('Community Journal', 'Journal - Community News');
    final article = extractArticle(page, url: Uri.parse('https://example.org/article'));
    expect(article.title, 'A garden for the neighbourhood');
  });

  test('schema articleBody supplies text on a script-rendered page', () {
    final body = List.filled(10, 'The garden opens at noon and neighbours share vegetables.').join(' ');
    final page = '<html><head><script type="application/ld+json">{'
        '"@type":"Article","headline":"The garden","articleBody":"$body","wordCount":90}'
        '</script></head><body></body></html>';
    final article = extractArticle(page, url: Uri.parse('https://example.org/story'));
    expect(article.text, contains('The garden opens'));
    expect(article.words, 90);
  });

  group('extraction', () {
    test('a news article: its text, title, byline, site and date; the furniture goes', () {
      final url = Uri.parse('https://dailyplanet.example/science/2026/mar/03/quieter-rice');
      final a = extractArticle(newsPage, url: url);
      expect(a.title, 'Scientists find a quieter way to grow rice', reason: 'og:title without the site');
      expect(a.byline, 'Jane Doe', reason: 'schema.org author; the meta author is an address');
      expect(a.site, 'The Daily Planet');
      expect(dateLabel(a.published!), '3 March 2026');
      expect(a.description, 'From The Daily Planet · 3 March 2026\n$url');
      expectAll(a.text, [
        'Farmers in three provinces',
        '“We expected the yield to fall,” said Dr Li Wei',
        'Rice paddies are among the largest',
        'How it works',
        'Fields are drained for seven days',
        'They are flooded again',
        'The surprise was how little',
        'The researchers now want to know',
        'A paddy left to dry for a week in May',
      ], [
        'We use cookies', 'Accept all', 'Sport', 'Culture', 'Search', 'Share on Twitter', 'Email',
        'Advertisement', 'Related', 'Drought hits the wheat belt', 'Get the Planet', 'newsletter', 'Topics',
        'Great news for the planet', 'Comments', 'Most read', 'Ten things to do', 'All rights reserved',
        'Script text', 'color: red', 'By Jane Doe', 'Scientists find',
      ]);

      final book = bookOf(a);
      final blocks = blocksOf(book);
      expect(blocks.first.role, BlockRole.heading);
      expect(blocks.first.text, a.title);
      expect(blocks.where((b) => b.text == a.title), hasLength(1), reason: 'the headline once');
      final caption = blocks.firstWhere((b) => b.text.startsWith('A paddy left'));
      expect(caption.role, BlockRole.caption, reason: 'a figure keeps its caption, shown not read');
      expect(blocks.firstWhere((b) => b.text.startsWith('From The Daily Planet')).role, BlockRole.caption);
      expect(blocks.firstWhere((b) => b.text.startsWith('The surprise')).role, BlockRole.quote);
      expect(blocks.firstWhere((b) => b.text.startsWith('Fields are drained')).role, BlockRole.listItem);
      final voice = spoken(book);
      expect(voice, startsWith('Scientists find a quieter way to grow rice\nBy Jane Doe\nFarmers in three'));
      expect(voice, isNot(contains('A paddy left')));
      expect(voice, isNot(contains('From The Daily Planet')));
    });

    test('a blog with a sidebar and comments: the post alone', () {
      final a = extractArticle(blogPage, url: Uri.parse('https://janes-allotment.example/2026/04/12/slow-garden/'));
      expect(a.title, 'Notes from a slow garden', reason: '"– Jane\'s Allotment" is the site');
      expect(a.byline, 'Jane');
      expect(a.site, "Jane's Allotment", reason: 'no site name given, but its titles end in it');
      expect(dateLabel(a.published!), '12 April 2026', reason: 'the date as the site wrote it, not moved to UTC');
      expectAll(a.text, [
        'This spring I decided to do less',
        'The broad beans went in late',
        'What I planted',
        'Broad beans, two short rows',
        'Early potatoes, in sacks by the shed',
        'Sweet peas along the fence',
        'The corner I left alone',
      ], [
        'Skip to content', 'Vegetables, weather', 'Home', 'Recipes', 'Posted on', 'Share this', 'Twitter',
        'The late frost', 'Posted in', 'Lovely post', 'blackfly were terrible', 'Leave a Reply', 'About me',
        'allotment in the north', 'Archives', 'Proudly powered', 'Notes from a slow garden',
      ]);
      expect(a.words, inInclusiveRange(100, 130));
    });

    test("a Wikipedia page in sections: every section, without the lists at its end", () {
      // As Wikipedia serves a phone: a <section> for every heading, and a
      // collapsed box inside one holding more text than any one section.
      // The box alone was taken for the article (794 words of Tagore's
      // 10,000), and the references, bibliography and links were read out.
      String para(String s) => '<p>$s ${'The poet wrote and composed and travelled widely across the world. ' * 6}</p>';
      final page = '<html><head><title>Rabindranath Tagore - Wikipedia</title></head><body><main>'
          '<div class="mw-content-ltr mw-parser-output">'
          '<section data-mw-section-id="0">${para('Rabindranath Tagore (Bengali: <span lang="bn-Latn-fonipa">[ˈrobind̪ɾonat̪ʰ]</span><sup>ⓘ</sup>; 7 May 1861) was a Bengali poet.')}</section>'
          '<section data-mw-section-id="1"><div class="mw-heading mw-heading2"><h2>Early life</h2></div>${para('Early life opens here.')}'
          '<div class="mw-collapsible"><div class="mw-collapsible-content">${para('A long quotation in a box.') * 4}</div></div></section>'
          '<section data-mw-section-id="2"><div class="mw-heading mw-heading2"><h2>Works</h2></div>${para('Works open here.')}'
          '<section data-mw-section-id="3"><div class="mw-heading mw-heading3"><h3>Poetry</h3></div>${para('Poetry opens here.')}</section></section>'
          '<section data-mw-section-id="7"><div class="mw-heading mw-heading2"><h2>Explanatory notes</h2></div>'
          '<ol><li>↑ His tutor and his teacher were not related.</li></ol></section>'
          '<section data-mw-section-id="4"><div class="mw-heading mw-heading2"><h2>References</h2></div>'
          '<ol class="references"><li id="cite_note-1">Dutta, K. (1995). Retrieved 12 April 2020.</li></ol></section>'
          '<section data-mw-section-id="5"><div class="mw-heading mw-heading2"><h2>Bibliography</h2></div>'
          '<ul><li>Tagore, Rabindranath (1952), Collected Poems and Plays, ISBN 978-0-02-615920-3</li></ul></section>'
          '<section data-mw-section-id="6"><div class="mw-heading mw-heading2"><h2>External links</h2></div>'
          '<ul><li>Works by Rabindranath Tagore at Project Gutenberg</li></ul></section>'
          '</div></main></body></html>';
      final a = extractArticle(page, url: Uri.parse('https://en.wikipedia.org/wiki/Rabindranath_Tagore'));
      expectAll(a.text, [
        'was a Bengali poet',
        'Early life opens here.',
        'A long quotation in a box.',
        'Works open here.',
        'Poetry opens here.',
      ], [
        'ˈrobind', 'ⓘ', 'Retrieved 12 April 2020', 'Collected Poems and Plays', 'Project Gutenberg',
        'References', 'Bibliography', 'External links', 'Explanatory notes', 'were not related',
      ]);
    });

    test('notes the text points at are kept at its end, small and not read; a list of sources goes', () {
      String para(String s) => '<p>$s ${'The mill was built and burned and built again by the same family. ' * 6}</p>';
      String page(String mark, String notes) => '<html><head><title>The seventh mill</title></head><body><article>'
          '${para('Nobody agreed about it.$mark')}${para('She counted them twice.')}'
          '$notes<h2>References</h2><ol><li>Marr, I. (1995). Mills of the valley.</li></ol></article></body></html>';
      final url = Uri.parse('https://almanac.example/mill');
      final linked = extractArticle(
          page('<sup><a href="#n1">[1]</a></sup>', '<h2>Notes</h2><ol><li id="n1">The parish book is silent here.</li></ol>'),
          url: url);
      expect(linked.text, isNot(contains('parish book')), reason: 'no part of what the article says');
      expect(linked.html, isNot(contains('Mills of the valley')));
      final book = bookOf(linked);
      final silent = [for (final s in book.sections) for (final b in s.blocks) if (b.role == BlockRole.footnote) b.text];
      expect(silent, containsAll(['Notes', contains('The parish book is silent here.')]));
      expect([for (final s in book.sections) for (final b in s.blocks) if (b.role == BlockRole.heading) b.text], isNot(contains('Notes')));

      final raised = extractArticle(page('<sup>1</sup>', '<h2>Footnotes</h2><ol><li>The parish book is silent here.</li></ol>'), url: url);
      expect(raised.html, contains('parish book'));
      final nowhere = extractArticle(page('', '<h2>Notes</h2><ol><li>The parish book is silent here.</li></ol>'), url: url);
      expect(nowhere.html, isNot(contains('parish book')), reason: 'nothing points at it');
    });

    test('a Wikipedia page: the article, without its references', () {
      final a = extractArticle(wikiPage, url: Uri.parse('https://en.wikipedia.org/wiki/Alpine_swift'));
      expect(a.title, 'Alpine swift', reason: '" - Wikipedia" is the site');
      expect(a.byline, isNull);
      expect(a.site, 'Wikipedia');
      expect(a.published, isNull);
      expectAll(a.text, [
        'is a species of bird in the swift family',
        'Like other swifts',
        'Description',
        'much larger than the common swift',
        'Behaviour',
        'It nests in colonies',
      ], [
        'edit', 'Contents', '1 Description', 'Kingdom', 'Animalia', 'Common swift', 'Pallid swift', 'Categories',
        'Apodidae', 'Navigation menu', 'Log in', 'last edited', 'Creative Commons', 'From Wikipedia',
      ]);

      final book = bookOf(a);
      // Left out: on a real page most references are not linked from the
      // text, and read out they were a long list of sources.
      expect(blocksOf(book).map((b) => b.text).join('\n'), isNot(contains('BirdLife International')));
      final voice = spoken(book);
      expectAll(voice, [
        'winters in Africa.',
        'during long migrations.',
      ], [
        'BirdLife', 'Non-stop flight', 'References', '[1]', '[2]',
      ]);
    });

    test('a Medium post: no author box, read time, claps or more stories', () {
      final a = extractArticle(
        mediumPage,
        url: Uri.parse('https://medium.com/@samrivera/the-quiet-joy-of-reading-aloud-1a2b3c'),
      );
      expect(a.title, 'The quiet joy of reading aloud');
      expect(a.byline, 'Sam Rivera');
      expect(a.site, 'Medium');
      expect(dateLabel(a.published!), '14 February 2026');
      expectAll(a.text, [
        'Photo by Someone on Unsplash',
        'My grandmother read to me every night',
        'I stumbled over half the words',
        'Why the voice matters',
        'A sentence read aloud has to be understood',
        'Reading aloud is the slowest way to read',
        'for page in book:',
        'These days I listen more than I read',
      ], [
        'The quiet joy', 'Sam Rivera', '6 min read', 'Feb 14, 2026', '1.2K', 'Follow', 'Sign in', 'Write',
        'Responses', 'More from', 'Ten books I reread', 'Recommended from Medium', 'not text', 'About', 'Help',
      ]);
      final blocks = blocksOf(bookOf(a));
      expect(blocks.firstWhere((b) => b.text.startsWith('for page')).role, BlockRole.code);
      expect(blocks.firstWhere((b) => b.text.startsWith('Reading aloud is')).role, BlockRole.quote);
      expect(blocks.firstWhere((b) => b.text.startsWith('Photo by')).role, BlockRole.caption);
    });

    test('a page that is mostly navigation has no article', () {
      expect(
        () => extractArticle(shopPage, url: Uri.parse('https://shop.example/')),
        throwsA(isA<ArticleProblem>().having((p) => p.message, 'message', 'There is no article on that page to read.')),
      );
    });

    test('pages to refuse say why: a browser check, a sign-in wall, a page drawn by script', () {
      Matcher problem(String start, {bool browse = false}) => throwsA(isA<ArticleProblem>()
          .having((p) => p.message, 'message', startsWith(start))
          .having((p) => p.browse, 'browse', browse));
      const cloudflare = '<!DOCTYPE html><html><head><title>Just a moment...</title></head><body>'
          '<div id="challenge-running">Checking if the site connection is secure</div>'
          '<script src="/cdn-cgi/challenge-platform/h/b/orchestrate/chl_page/v1"></script></body></html>';
      expect(() => extractArticle(cloudflare, url: Uri.parse('https://news.example/a')),
          problem(browserCheckMessage, browse: true));

      const login = '<html><body><h1>Sign in</h1><form><input name="user"><input type="password" name="pw">'
          '<button>Sign in</button></form><p>Welcome back. Sign in to read your saved stories.</p></body></html>';
      expect(() => extractArticle(login, url: Uri.parse('https://news.example/account/login?next=/a')),
          problem('That page asks you to sign in first', browse: true));
      expect(() => extractArticle(login, url: Uri.parse('https://forum.example/thread/12')),
          problem('That page asks you to sign in first', browse: true), reason: 'a password box and little else');

      final paywall = '<html><body><article><h1>Big story</h1><p>${'The first lines of a story that goes on. ' * 4}</p>'
          '<div class="gate"><p>Subscribe to continue reading. Already a subscriber? Log in.</p></div></article></body></html>';
      expect(() => extractArticle(paywall, url: Uri.parse('https://paper.example/big-story')),
          problem('That page asks you to sign in first', browse: true));

      const app = '<!doctype html><html><head><title>Reader</title></head><body><div id="root"></div>'
          '<script>render(document.getElementById("root"))</script></body></html>';
      expect(() => extractArticle(app, url: Uri.parse('https://app.example/post/1')),
          problem('There is no article on that page to read.'));
    });

    test('a long article with a login box in its header is still read', () {
      final page = '<html><body><header><form><input type="password"></form></header><article><h1>Long read</h1>'
          '${'<p>A paragraph of the long read, with enough words in it to count as text.</p>' * 12}</article></body></html>';
      final a = extractArticle(page, url: Uri.parse('https://mag.example/long-read'));
      expect(a.words, greaterThan(100));
    });

    test('what is written out is XML the book parser reads, whatever the page held', () {
      final page = '<html><head><title>Fish &amp; chips</title></head><body><article>'
          '<p>Fish &amp; chips cost < 5 pounds, "always" and \'forever\' & more${String.fromCharCode(0)}${String.fromCharCode(0x0B)} here.</p>'
          '<p lang="fr">Un paragraphe en français, assez long pour compter comme du texte.</p>'
          '<p>A third paragraph with more than enough words to make an article of it.</p>'
          '<figure><img src="x.jpg"><figcaption>A caption &lt;b&gt;</figcaption></figure></article></body></html>';
      final a = extractArticle(page, url: Uri.parse('https://food.example/chips'));
      expect(a.title, 'Fish & chips');
      final blocks = blocksOf(bookOf(a));
      // The caption has its own role only when the XML parser read the file
      // (the lenient fallback has none).
      expect(blocks.where((b) => b.role == BlockRole.caption).map((b) => b.text), contains('A caption <b>'));
      expect(blocks.map((b) => b.text), contains('Fish & chips cost < 5 pounds, "always" and \'forever\' & more here.'));
      expect(blocks.firstWhere((b) => b.text.startsWith('Un paragraphe')).language, 'fr');
    });

    test('a date or a name inside a sentence stays; the same as a line of its own goes', () {
      const page = '<html><body><article>'
          '<div class="post-date">3 March 2026</div>'
          '<p>On <span class="date">3 March</span>, the council met, and <span class="author">Jane Doe</span> '
          'spoke first about the bridge and the flooding of last winter.</p>'
          '<p>By the end of the evening the vote was taken, and the bridge will be rebuilt next spring.</p>'
          '<p>Work starts in April, when the river is low enough to let the builders in safely.</p>'
          '</article></body></html>';
      final a = extractArticle(page, url: Uri.parse('https://town.example/news/bridge'));
      expect(a.text, contains('On 3 March, the council met, and Jane Doe spoke first'));
      expect(a.text, contains('By the end of the evening'), reason: 'a sentence, not a byline');
      expect(a.text, isNot(startsWith('3 March 2026')));
    });

    test('a table laid out to hold the text is read; a table of data is not', () {
      final page = '<html><body><table><tr><td class="nav"><a href="/">Home</a></td><td>'
          '${'<p>Text of an old page laid out in a table, long enough to be a paragraph.</p>' * 6}'
          '<table class="data"><tr><td>Year</td><td>1999</td></tr></table></td></tr></table></body></html>';
      final a = extractArticle(page, url: Uri.parse('https://old.example/page.html'));
      expect(a.text, contains('Text of an old page'));
      expect(a.text, isNot(contains('1999')));
    });
  });

  group('parser', () {
    test('passes over a second <html>, <head> and <body>, and ends a head left open', () {
      final doc = parseHtml('<html><head><title>T</title><html><head></head><body><div id="a">One</div><body><p>Two</p>');
      final body = doc.elements.firstWhere((e) => e.tag == 'body');
      expect([for (final e in doc.elements) e.tag], ['html', 'head', 'title', 'body', 'div', 'p']);
      expect(body.textContent, 'OneTwo');
      expect(parseHtml('<head><title>T</title><div>One</div>').elements.firstWhere((e) => e.tag == 'div').parent!.tag, isNot('head'));
    });

    test('ends a block round a button left open', () {
      final doc = parseHtml('<ul><li><button>Menu</li></ul><p>Text</p>');
      expect(doc.elements.firstWhere((e) => e.tag == 'p').parent!.tag, isNot('button'));
    });

    String texts(HtmlNode n) => n.descendants.where((d) => d.isText).map((d) => d.text.trim()).where((t) => t.isNotEmpty).join('|');

    test('it closes what pages leave open', () {
      final doc = parseHtml('<ul><li>one<li>two</ul><p>a<p>b<div>c</div><dl><dt>t<dd>d</dl>'
          '<table><tr><td>x<td>y<tr><td>z</table>');
      final els = doc.elements.toList();
      expect(els.where((e) => e.tag == 'li').map((e) => e.textContent), ['one', 'two']);
      expect(els.where((e) => e.tag == 'p').map((e) => e.textContent), ['a', 'b']);
      expect(els.firstWhere((e) => e.tag == 'div').parent!.tag, isNot('p'), reason: 'a div ends an open p');
      expect(els.where((e) => e.tag == 'td').map((e) => e.textContent), ['x', 'y', 'z']);
      expect(els.where((e) => e.tag == 'tr'), hasLength(2));
      expect(els.where((e) => e.tag == 'dd').single.textContent, 'd');
    });

    test('attributes, entities, comments and raw text', () {
      final doc = parseHtml('<!-- <p>hidden</p> --><a href=/x data-x="1" HIDDEN class=\'c d\'>R&amp;D &eacute;t&eacute;</a>'
          '<script>if (a < b) document.write("</div><p>no</p>")</script><style>p{}</style>'
          '<title>A &amp; B</title><br/></br><img src="a.png"/>after');
      final a = doc.elements.firstWhere((e) => e.tag == 'a');
      expect(a.attrs, {'href': '/x', 'data-x': '1', 'hidden': '', 'class': 'c d'});
      expect(a.textContent, 'R&D été');
      expect(doc.elements.firstWhere((e) => e.tag == 'script').textContent, contains('</div><p>no</p>'));
      expect(doc.elements.where((e) => e.tag == 'p'), isEmpty, reason: 'nothing parsed out of the comment or script');
      expect(doc.elements.firstWhere((e) => e.tag == 'title').textContent, 'A & B');
      expect(doc.elements.where((e) => e.tag == 'br'), hasLength(2));
      expect(texts(doc), endsWith('after'));
    });

    test('stray end tags are passed over and deep nesting stays a tree', () {
      final doc = parseHtml('</div></span><p>kept</p></b>');
      expect(texts(doc), 'kept');
      final deep = parseHtml('${'<div>' * 5000}deep${'</div>' * 10}');
      expect(texts(deep), 'deep');
      expect(deep.descendants.length, greaterThan(400));
    });
  });

  group('a paper made a page by LaTeXML, as on arXiv', () {
    final body = [
      for (var i = 0; i < 6; i++)
        '<div class="ltx_para"><p class="ltx_p">The tide at the harbour wall was measured each hour of that year, and in month $i it stood '
            'higher than any of the tables had allowed for, which nobody could explain.</p></div>',
    ].join();
    String person(String name, [String more = '']) =>
        '<span class="ltx_creator ltx_role_author"><span class="ltx_personname">$name$more</span></span>';
    String paper({String head = '', String authors = '', String rest = ''}) =>
        '<html><head><title>1Tide Tables</title></head><body><div class="ltx_page_main"><article class="ltx_document">$head$authors'
        '<section class="ltx_section"><h2 class="ltx_title ltx_title_section"><span class="ltx_tag">1 </span>Tide Tables</h2>$body$rest</section>'
        '</article></div></body></html>';
    final at = Uri.parse('https://arxiv.org/html/2401.01234');

    test('has its title and its writers, and not where they work', () {
      final got = extractArticle(
        paper(
          head: '<h1 class="ltx_title ltx_title_document">On Tides:<br class="ltx_break"><span class="ltx_ERROR undefined">\\subtitlefont</span>A Year of Them</h1>',
          authors: '<div class="ltx_authors">'
              '${person('Ada Reed', '<br>Department of Harbours<br><span>ada@harbour.example</span>')}'
              '${person('Tom Vane<span class="ltx_note ltx_role_footnotemark"><sup>1</sup><span class="ltx_note_type">footnotemark: </span>1</span>')}'
              '${person('Ines Marr')}</div><div class="ltx_dates">(May 2026)</div>',
          rest: '<ul><li><span class="ltx_bib_author">G. R. Other</span> (2013)</li></ul>',
        ),
        url: at,
      );
      expect((got.title, got.byline), ('On Tides: A Year of Them', 'Ada Reed, Tom Vane and Ines Marr'));
      for (final gone in ['harbour.example', 'Department', 'footnotemark', 'subtitlefont', 'May 2026']) {
        expect(got.html, isNot(contains(gone)), reason: gone);
      }
    });

    test('one that does not say its title has the one it is known by', () {
      expect(extractArticle(paper(), url: at, fallbackTitle: 'The Tides').title, 'The Tides');
      expect(extractArticle(paper(), url: at).title, '1Tide Tables');
    });

    test('a short formula stays in its sentence, and commands left in the words go', () {
      final got = extractArticle(
        paper(
          rest: '<p class="ltx_p">If <math alttext="r=3/4" display="inline"><semantics><mrow><mi>r</mi><mo>=</mo><mn>3/4</mn></mrow>'
              '<annotation encoding="application/x-tex">r=3/4</annotation></semantics></math>, the wall holds all year.</p>'
              r'<p class="ltx_p">A \lx@glossaries@gls@link{main}{tide}{{{}}{\color[rgb]{0.4,0,0}tide}} is a rise of the sea '
              r'\cite[cite]{\@@bibref{Authors Phrase1}{reed2020}{\@@citephrase{(}}{\@@citephrase{)}}}as seen from the shore.</p>',
        ),
        url: at,
      );
      expect(got.html, contains('If r=3/4, the wall holds'));
      expect(got.html, contains('A tide is a rise of the sea as seen from the shore.'));
    });
  });
}
