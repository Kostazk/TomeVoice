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
}
