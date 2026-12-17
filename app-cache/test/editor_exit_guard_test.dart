import 'package:century_ai/features/camera_pages/presentation/widgets/editor_exit_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Back exits immediately until the first editor action', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Home'))));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));

    Future<void> openEditor() async {
      var active = false;
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: StatefulBuilder(
              builder: (_, update) => EditorExitGuard(
                hasActivity: active,
                child: Center(
                  child: TextButton(
                    onPressed: () => update(() => active = true),
                    child: Text(active ? 'Edited' : 'Edit'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackButton), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
    }

    await openEditor();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);

    await openEditor();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final dialog = tester.widget<Dialog>(find.byType(Dialog));
    expect(dialog.backgroundColor, Colors.white);
    expect(dialog.surfaceTintColor, Colors.transparent);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Edited'), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exit'));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);

    await openEditor();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
  });
}
