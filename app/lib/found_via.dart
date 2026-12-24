import 'x_thread.dart' show xPostOf;

/// Where its reader came by an article: the post that led there, a site, or
/// whoever sent it.
class FoundVia {
  const FoundVia(this.name, [this.url]);

  /// "Alex Colston on X", "Facebook", "Maria".
  final String name;
  final Uri? url;

  Map<String, Object?> toJson() => {'name': name, if (url != null) 'url': '$url'};

  static FoundVia? fromJson(Object? o) {
    if (o is! Map || o['name'] is! String) return null;
    final name = (o['name'] as String).trim();
    final url = o['url'] is String ? Uri.tryParse(o['url'] as String) : null;
    return name.isEmpty ? null : FoundVia(name, url != null && url.host.isNotEmpty ? url : null);
  }

  /// What the reader wrote: a link, a name, or both.
  static FoundVia? of(String words) {
    final m = RegExp(r'https?://\S+', caseSensitive: false).firstMatch(words);
    final url = m == null ? null : Uri.tryParse(m[0]!);
    final name = (m == null || url == null || url.host.isEmpty ? words : words.replaceRange(m.start, m.end, ' '))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (url == null || url.host.isEmpty) return name.isEmpty ? null : FoundVia(name);
    return FoundVia(name.isEmpty ? _nameOf(url) : name, url);
  }

  static String _nameOf(Uri url) {
    final host = url.host.toLowerCase().replaceFirst(RegExp(r'^(www|m|mobile|old|l)\.'), '');
    final first = url.pathSegments.firstOrNull ?? '';
    if (xPostOf(url) != null) return first == 'i' ? 'X' : '@$first on X';
    final site = const {
      'x.com': 'X',
      'twitter.com': 'X',
      'facebook.com': 'Facebook',
      'fb.com': 'Facebook',
      'fb.watch': 'Facebook',
      'bsky.app': 'Bluesky',
      'instagram.com': 'Instagram',
      'threads.net': 'Threads',
      'threads.com': 'Threads',
      'linkedin.com': 'LinkedIn',
      'reddit.com': 'Reddit',
      'redd.it': 'Reddit',
      't.me': 'Telegram',
      'youtube.com': 'YouTube',
      'youtu.be': 'YouTube',
      'news.ycombinator.com': 'Hacker News',
    }[host];
    if (site == 'Reddit' && first == 'r' && url.pathSegments.length > 1) return 'r/${url.pathSegments[1]} on Reddit';
    return site ?? host;
  }
}
