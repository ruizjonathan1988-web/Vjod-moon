import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/vjod_home_widget.dart';

void main() {
  test('VJOD 5.54 : la ligne du widget Ce soir', () {
    expect(widgetLine(series: false, year: 2024, genre: 'Comédie'), 'Film · 2024 · Comédie');
    expect(widgetLine(series: true), 'Série');
  });
}
