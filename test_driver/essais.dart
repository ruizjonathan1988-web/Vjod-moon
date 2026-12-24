// Le côté machine des essais sur appareil simulé (tool/essais/LISEZMOI.md) :
// attend le verdict de integration_test/essais/essais_test.dart.
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  timeout: const Duration(minutes: 28),
  writeResponseOnFailure: true,
);
