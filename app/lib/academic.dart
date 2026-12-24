/// Whether a text is an academic one: a journal's article, a chapter, a
/// thesis. Few pages say so of themselves, so it is known by the site it is
/// from, by what such a text opens with, and by the way it cites.
library;

import 'package:tomevoice_document/tomevoice_document.dart';

/// Sites that hold little else.
const _hosts = {
  'jstor.org', 'doi.org', 'academia.edu', 'researchgate.net', 'arxiv.org', 'ssrn.com', 'philpapers.org',
  'philarchive.org', 'springer.com', 'sagepub.com', 'tandfonline.com', 'wiley.com', 'sciencedirect.com',
  'academic.oup.com', 'journals.uchicago.edu', 'muse.jhu.edu', 'brill.com', 'degruyter.com', 'degruyterbrill.com',
  'pdcnet.org', 'projecteuclid.org', 'plos.org', 'pnas.org', 'royalsocietypublishing.org', 'mdpi.com',
  'frontiersin.org', 'nber.org', 'aeaweb.org', 'semanticscholar.org', 'hal.science', 'persee.fr', 'erudit.org',
  'journals.openedition.org', 'pubmed.ncbi.nlm.nih.gov', 'pmc.ncbi.nlm.nih.gov', 'plato.stanford.edu', 'iep.utm.edu',
  'psyarxiv.com', 'osf.io', 'biorxiv.org', 'medrxiv.org', 'didaktorika.gr', 'ejournals.epublishing.ekt.gr',
};

/// Whether [url] is on a site that holds little but academic texts.
bool academicSite(Uri url) {
  final host = url.host.toLowerCase();
  if (host == 'daily.jstor.org') return false; // Its magazine.
  if (host == 'cambridge.org' || host == 'www.cambridge.org') return url.path.startsWith('/core/');
  return _hosts.any((h) => host == h || host.endsWith('.$h'));
}

/// From this many words on, a text in a file is as long as a book.
const bookWords = 40000;

final _doi = RegExp(r'\b(?:doi\.org/|doi:?\s*(?:https?://\S*?)?)10\.\d{4,9}/', caseSensitive: false);
final _stable = RegExp(r'Stable URL|jstor\.org/stable', caseSensitive: false);
final _issn = RegExp(r'\bISSN\b');
final _volume = RegExp(r'\bVol(?:ume|\.)?\s*\d+\s*[,:(]?\s*(?:No|Issue|Iss|Number)\b\.?\s*\d+', caseSensitive: false);
final _keywords = RegExp(r'^\s*(?:Key\s?words|Λέξεις[- ]κλειδιά)\b', caseSensitive: false, unicode: true);
final _thesis = RegExp(
  r'\b(?:thesis|dissertation) (?:is |was )?(?:submitted|presented)\b|\bsubmitted (?:in|for|to)\b[^.]{0,80}\bdegree\b|'
  r'διδακτορική διατριβή|διπλωματική εργασία',
  caseSensitive: false,
  unicode: true,
);
final _abstract = RegExp(r'^(?:Abstract|Περίληψη|Résumé|Zusammenfassung)\s*(?:[.:—–-]|$)', caseSensitive: false, unicode: true);
final _works = RegExp(
  r'^(?:\d+\.?\s*)?(?:References|Bibliography|Works Cited|Literature Cited|Reference List|Notes and References|'
  r'Βιβλιογραφία|Βιβλιογραφικές αναφορές|Bibliographie|Literaturverzeichnis|Literatur)\s*:?$',
  caseSensitive: false,
  unicode: true,
);

/// "(Rose 1981: 45)", "(see Smith and Jones, 2004a)".
final _cited = RegExp(r'\([^()\d]{2,80}\b(?:1[6-9]|20)\d\d[a-z]?\b[^()]{0,40}\)');

/// Whether [book] reads as an academic text. A page from a site that holds
/// nothing else is one whatever it reads like.
bool readsAcademic(Book book) {
  final address = Uri.tryParse(book.metadata.identifier ?? '');
  final page = address != null && (address.isScheme('http') || address.isScheme('https'));
  if (page && academicSite(address)) return true;

  final blocks = [
    for (final s in book.sections)
      for (final b in s.blocks)
        if (b.text.trim().isNotEmpty) b.text.trim(),
  ];
  // What it opens with: the first two pages or so.
  final opening = <String>[];
  var words = 0;
  for (final b in blocks) {
    opening.add(b);
    words += countWords(b);
    if (words > 700) break;
  }
  bool opens(RegExp r) => opening.any(r.hasMatch);

  // As long as a book, it is one, with an ISSN or a DOI on its first pages or
  // not, unless it says it was handed in for a degree.
  if (book.wordCount >= bookWords) return opens(_thesis);

  final works = blocks.length > 4 && blocks.skip(blocks.length ~/ 3).any(_works.hasMatch);
  final summed = opens(_abstract);
  if (summed && (works || opens(_keywords) || opens(_doi))) return true;
  if (works && _citations(blocks) >= 8) return true;
  // A page can speak of a DOI or a journal's volume; a file that opens with
  // one is what it names.
  return !page && (opens(_stable) || opens(_doi) || opens(_issn) || (works && opens(_volume)));
}

int _citations(List<String> blocks) {
  var n = 0;
  for (final b in blocks) {
    n += _cited.allMatches(b).length;
    if (n >= 8) break;
  }
  return n;
}
