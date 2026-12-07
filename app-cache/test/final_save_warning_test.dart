import 'package:century_ai/core/constants/final_save_credits.dart';
import 'package:century_ai/features/camera_pages/presentation/widgets/toolbar/credit_usage_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('coin pill shows the remaining balance and opens usage', (
    tester,
  ) async {
    const limit = FinalSaveCredits.limit;
    final ring = find.descendant(
      of: find.byType(CreditUsageButton),
      matching: find.byType(CircularProgressIndicator),
    );

    for (final used in [0, limit, limit ~/ 2]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(child: CreditUsageButton(used: used, size: 40)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('${limit - used}'), findsOneWidget);
      expect(
        tester.widget<CircularProgressIndicator>(ring).value,
        used / limit,
      );
    }

    final size = tester.getSize(find.byType(CreditUsageButton));
    expect(size.height, 40);
    expect(size.width, greaterThan(size.height));

    await tester.tap(find.byType(CreditUsageButton));
    await tester.pumpAndSettle();

    expect(find.text('Coin Usage'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
  });

  testWidgets('each successive debit can display its updated usage', (
    tester,
  ) async {
    const limit = FinalSaveCredits.limit;
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );

    for (var used = 1; used <= limit; used++) {
      final dismissed = showCreditUsageDialog(page, used);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Total: $limit coins | Used: $used coins | '
          'Remaining: ${limit - used} coins',
        ),
        findsOneWidget,
      );
      expect(
        find.byIcon(Icons.warning_rounded),
        used / limit > 0.70 ? findsOneWidget : findsNothing,
      );
      expect(find.text('${(100 * used / limit).round()}%'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await dismissed;
    }
  });
}
