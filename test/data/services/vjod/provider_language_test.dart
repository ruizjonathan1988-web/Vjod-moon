// « Regarder » lance directement la langue du serveur quand les langues Ma TV
// ne sont pas réglées : la langue audio du compte devient une étiquette de
// fournisseur.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/provider_catalog_access.dart';

void main() {
  test('langue du serveur → étiquette de fournisseur', () {
    expect(providerTagOfLanguage('fra'), 'FR');
    expect(providerTagOfLanguage('fre'), 'FR');
    expect(providerTagOfLanguage('FR'), 'FR');
    expect(providerTagOfLanguage('eng'), 'EN');
    expect(providerTagOfLanguage('ger'), 'DE');
    expect(providerTagOfLanguage('jpn'), 'JP');
    expect(providerTagOfLanguage('zho'), 'CN');
    expect(providerTagOfLanguage('auto'), '');
    expect(providerTagOfLanguage(''), '');
    expect(providerTagOfLanguage('xyz'), '');
  });
}
