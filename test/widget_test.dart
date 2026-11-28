import 'package:flutter_test/flutter_test.dart';

import 'package:cleanscan/main.dart';

void main() {
  testWidgets('DocScanning app builds smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const CleanScanApp());
    expect(find.text('DocScanning'), findsOneWidget);
  });
}
