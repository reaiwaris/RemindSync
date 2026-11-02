import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// The date picker in the task sheet is a *framework* widget: it renders in whatever
/// locale `MaterialApp` declares. With no delegates it falls back to English —
/// "Select date", "October 2026", "Cancel"/"OK" — on a Chinese phone, which is what the
/// device screenshot showed. These assertions pin the fix at the framework level rather
/// than trusting a visual check.
void main() {
  Widget app() => MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showDatePicker(
                  context: context,
                  initialDate: DateTime(2026, 10, 19),
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2030),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

  testWidgets('the date picker uses Chinese labels, not English ones', (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('取消'), findsOneWidget);
    expect(find.text('确定'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
    expect(find.text('OK'), findsNothing);
  });

  testWidgets('the month header is Chinese, not "October 2026"', (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('2026年10月'), findsOneWidget);
    expect(find.text('October 2026'), findsNothing);
  });
}
