// A suggested title that loses what the article's own title named gives way
// to it.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/title_names.dart';

void main() {
  const garden = 'The Rice Miracle of Amina Diallo in Senegal';
  const text = '$garden\n\nFor years the farmer Amina Diallo grew rice near the river. The miracle, she says, was water. '
      'Neighbours in Senegal copied her, and the plan that Diallo drew spread to others who grew rice.';

  test('names are the words the article itself writes with a capital', () {
    // Rice and Miracle have one only because titles do.
    expect(namesInTitle(garden, text), {'amina', 'diallo', 'senegal'});
    expect(namesInTitle('A Quiet Year', 'It was a quiet year. Quiet, that is, for some.'), isEmpty);
  });

  test('half the names are enough, in another form too', () {
    expect(keepsNames(garden, 'How Amina Diallo brought water to her fields', text), isTrue);
    expect(keepsNames(garden, 'Diallo’s plan for Senegalese rice', text), isTrue);
    expect(keepsNames(garden, 'African farmers find a new way with water', text), isFalse);
    expect(keepsNames(garden, 'Senegal’s farmers find a new way with water', text), isFalse, reason: 'one of three');
  });

  test('a title that cannot be judged gives way', () {
    expect(keepsNames('A Quiet Year', 'Village life in 2025', 'It was a quiet year.'), isTrue, reason: 'it names nothing');
    expect(keepsNames('For years the farmer Amina Diallo…', 'Rice by the river', text), isTrue, reason: 'a first line cut short');
    const greek = 'Η ομιλία έγινε στην Αθήνα. Στην πλατεία μίλησε ο Κώστας Παππάς για την Αθήνα.';
    expect(keepsNames('Ο Κώστας Παππάς στην Αθήνα', 'A speech in the square', greek), isTrue, reason: 'another alphabet');
    expect(keepsNames('Ο Κώστας Παππάς στην Αθήνα', 'Ομιλία του Κώστα Παππά', greek), isTrue);
    expect(keepsNames('Ο Κώστας Παππάς στην Αθήνα', 'Μια ομιλία στην πλατεία', greek), isFalse);
  });

  group('a name the article never gives', () {
    const coward = 'Ο δειλός\n\nΟ δειλός δεν φοβάται μόνο τους αντιπάλους του. Δειλός είναι ο πρωθυπουργός που κρύβεται από '
        'τη Βουλή, κι ας του το ζήτησε η Μαρία Καρυστιανού.';

    test('is found, whatever word it was made of', () {
      expect(madeUpNames(coward, title: 'Κριτική στον Μιχάλη Δειλό'), {'Μιχάλη Δειλό'});
      expect(madeUpNames(coward, title: 'Μιχάλης Δειλός: μια κριτική'), {'Μιχάλης Δειλός'});
      expect(madeUpNames(coward, title: 'Ο δειλός πρωθυπουργός', summary: 'Ο συγγραφέας επικρίνει τον Μιχάλη Δειλό.'), {'Μιχάλη Δειλό'});
    });

    test('is found in Greek as a surname by itself, and wherever it stands', () {
      const liar = 'Γράμμα σε έναν ψεύτη\n\nΜας είπες ότι θα σχίσεις τα μνημόνια και υπέγραψες ένα τρίτο. Σήμερα επιστρέφεις με βιβλίο.';
      expect(madeUpNames(liar, title: 'Κριτική στο βιβλίο του Τσίπρα'), {'Τσίπρα'});
      const summary = 'Ο συγγραφέας επικρίνει τον Αλέξη Τσίπρα. Ο Τσίπρας, λέει, επιστρέφει. Ζητάει την αλήθεια για την Ελλάδα.';
      final made = madeUpNames(liar, title: 'Γράμμα σε έναν ψεύτη', summary: summary);
      expect(made, containsAll(['Αλέξη Τσίπρα']));
      expect(withoutNames(summary, made), 'Ζητάει την αλήθεια για την Ελλάδα.');
      expect(saysName('Το βιβλίο του Τσίπρα', made), isTrue);
      expect(madeUpNames(liar, title: 'Γράμμα σε έναν ψεύτη', summary: 'Για την Ελλάδα, τη Βουλή και την Ευρώπη.'), isEmpty);
    });

    test('is not one the article has, in another form too, or a title’s own capitals', () {
      expect(madeUpNames(coward, title: 'Ο Δειλός Πρωθυπουργός', summary: 'Το αίτημα της Μαρίας Καρυστιανού έμεινε αναπάντητο.'), isEmpty);
      expect(madeUpNames(text, title: 'How Senegal Learned Clever Farming', summary: 'Farmer Amina Diallo shared her plan.'), isEmpty);
      expect(madeUpNames('Farmers in the US and the E.U. sell less.', title: 'Rice', summary: 'Sales fell in the United States and the European Union.'),
          isEmpty);
    });

    test('in a title with a capital on every word, is told by the summary', () {
      expect(madeUpNames(text, title: 'Peter Rivers Brings Water', summary: 'The author praises Peter Rivers for his plan.'), {'Peter Rivers'});
    });

    test('is found in English too, of a Greek article', () {
      expect(madeUpNames(coward, title: 'Criticism of Michalis Deilos'), {'Michalis Deilos'});
      expect(madeUpNames(coward, title: 'The coward', summary: 'He criticises Prime Minister Kyriakos Mitsotakis.'), {'Kyriakos Mitsotakis'});
      expect(madeUpNames(coward, title: 'Mitsotakis, a coward'), {'Mitsotakis'});
      expect(madeUpNames(coward, title: 'Criticism of the Prime Minister', summary: 'The Greek Parliament waits. Maria Karystianou asked him.'), isEmpty);
      const named = 'Ο Κυριάκος Μητσοτάκης μίλησε στη Βουλή. Απάντησε ο Ευάγγελος Βενιζέλος, και μετά πάλι ο Μητσοτάκης.';
      expect(madeUpNames(named, title: 'Kyriakos Mitsotakis in Parliament', summary: 'Evangelos Venizelos answered him in Athens, Attica.'), isEmpty);
      expect(madeUpNames('A cowardly prime minister.', title: 'Ο Μιχάλης Δειλός'), isEmpty, reason: 'no telling');
    });

    test('goes with its sentence', () {
      expect(withoutNames('It is about rice. It praises Peter Rivers for it. Water was scarce.', {'Peter Rivers'}),
          'It is about rice. Water was scarce.');
      expect(withoutNames('It praises Peter Rivers.', {'Peter Rivers'}), isEmpty);
    });
  });
}
