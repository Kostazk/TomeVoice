// Greek as it is written today: in capitals, and as a picture's words come
// back from Tesseract.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ComicLine;
import 'package:tomevoice_spike/greek_text.dart';

ComicLine line(String text, {int at = 0, double sure = 90}) =>
    ComicLine(text, left: 50, top: 100 + at * 42, right: 950, bottom: 130 + at * 42, confidence: sure);

void main() {
  test('capitals have no accents', () {
    expect(inCapitals('Κριτική στο καθεστώς'), 'ΚΡΙΤΙΚΗ ΣΤΟ ΚΑΘΕΣΤΩΣ');
    expect(inCapitals('Πάντα επικαθορισμένος'), 'ΠΑΝΤΑ ΕΠΙΚΑΘΟΡΙΣΜΕΝΟΣ');
    expect(inCapitals('Όταν ήρθε η Άνοιξη'), 'ΟΤΑΝ ΗΡΘΕ Η ΑΝΟΙΞΗ');
  });

  test('but for “or”, and the dots that keep two vowels apart', () {
    expect(inCapitals('Τώρα ή ποτέ'), 'ΤΩΡΑ Ή ΠΟΤΕ');
    expect(inCapitals('Μάιος, προϊόν, Αϊτή'), 'ΜΑΪΟΣ, ΠΡΟΪΟΝ, ΑΪΤΗ');
    expect(inCapitals('Θωμαΐδης'), 'ΘΩΜΑΪΔΗΣ');
  });

  test('other languages keep theirs', () {
    expect(inCapitals('Café · 8 min left'), 'CAFÉ · 8 MIN LEFT');
    expect(inCapitals(''), '');
  });

  test('old accents become the one there is now', () {
    expect(modernGreek('Ἔρευνα εἶναι ὅτι κανεὶς'), 'Έρευνα είναι ότι κανείς');
    expect(modernGreek('απὀ παροχἡ ἐμφραγμα ὀχθη'), 'από παροχή έμφραγμα όχθη');
    expect(modernGreek('Ἑκτροχιασμός Ῥώμη'), 'Εκτροχιασμός Ρώμη');
    expect(modernGreek('τῆς οἱ Οἱ ἢ'), 'της οι Οι ή');
  });

  test('an accent too far from the end is none, and the sign for a millionth is a letter', () {
    expect(modernGreek('Ύπενθυμίζεται'), 'Υπενθυμίζεται');
    expect(modernGreek('ο άνθρωπός μου'), 'ο άνθρωπός μου');
    expect(modernGreek('\u00B5ε το πρόγρα\u00B5\u00B5α'), 'με το πρόγραμμα');
    expect(modernGreek('5 \u00B5m wide'), '5 \u00B5m wide');
  });

  test('names in Latin letters are taken where the Greek has no word', () {
    final greek = [line('Το λογισμικό Ρτεάαίος. της Ιηίε]]εχα, είπε'), line('ο Μασκ και οι ΗΠΑ', at: 1)];
    final both = [line('To λογισμικό Predator. της Intellexa, elme'), line('ο Maok και οι HIIA', at: 1)];
    expect(mayHaveLatin(greek), isTrue);
    expect([for (final l in withLatinNames(greek, both)) l.text], ['Το λογισμικό Predator. της Intellexa, είπε', 'ο Μασκ και οι ΗΠΑ']);
  });

  test('plain Greek is not read twice, nor put together with other lines', () {
    expect(mayHaveLatin([line('Ο Τραμπ είπε ότι ο άνθρωπός μας στις ΗΠΑ, κ.λπ., δεν θα έρθει.')]), isFalse);
    final greek = [line('της Ιηίε]]εχα,')];
    expect(withLatinNames(greek, [line('της Intellexa,', at: 5)]).single.text, 'της Ιηίε]]εχα,');
    expect(withLatinNames(greek, [line('Intellexa,')]).single.text, 'της Ιηίε]]εχα,');
  });
}
