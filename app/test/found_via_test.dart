// Where an article was found: read from a link, a name or both, and kept.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/found_via.dart';

void main() {
  test('a link is known by whose post it is, or by its site', () {
    String? name(String words) => FoundVia.of(words)?.name;
    expect(name('https://x.com/ada/status/123?s=20'), '@ada on X');
    expect(name('https://x.com/i/status/123'), 'X');
    expect(name('https://x.com/ada'), 'X');
    expect(name('https://m.facebook.com/groups/1/posts/2'), 'Facebook');
    expect(name('https://www.reddit.com/r/mills/comments/1'), 'r/mills on Reddit');
    expect(name('https://news.ycombinator.com/item?id=1'), 'Hacker News');
    expect(name('https://www.site.test/letters'), 'site.test');
  });

  test('a name is kept as it was written, with the link beside it', () {
    final both = FoundVia.of('  Maria,  on the phone https://x.com/ada/status/123 ')!;
    expect(both.name, 'Maria, on the phone');
    expect('${both.url}', 'https://x.com/ada/status/123');
    expect(FoundVia.of('Maria')!.url, isNull);
    expect(FoundVia.of('  '), isNull);
  });

  test('kept and read back', () {
    final via = FoundVia.of('https://x.com/ada/status/123')!;
    final again = FoundVia.fromJson(via.toJson())!;
    expect((again.name, again.url), (via.name, via.url));
    expect(FoundVia.fromJson({'name': ' '}), isNull);
    expect(FoundVia.fromJson('x'), isNull);
  });
}
