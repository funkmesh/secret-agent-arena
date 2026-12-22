// Basic smoke test: the app boots and shows the home screen.

import 'package:secret_agent_arena/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('home screen renders with New Game', (tester) async {
    await tester.pumpWidget(const SecretAgentApp());
    await tester.pump();
    expect(find.text('New Game'), findsOneWidget);
    expect(find.text('SECRET AGENT'), findsOneWidget);
  });
}
