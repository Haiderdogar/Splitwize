import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splitwize/screens/create_bill_screen.dart';
import 'package:splitwize/screens/quick_split_math.dart';
import 'package:splitwize/screens/quick_split_screen.dart';
import 'package:splitwize/screens/split_wheel.dart';
import 'package:splitwize/theme.dart';
import 'package:splitwize/utils/money.dart';

void main() {
  final pkr = QuickMoney('PKR');

  test('exact input, currency precision and invalid entries', () {
    expect(pkr.parse('100.01'), 10001);
    expect(pkr.format(10001), '100.01');
    for (final invalid in ['', '-1', '0', '1.234', 'NaN', '1e3', '123,400']) {
      expect(pkr.parse(invalid), isNull);
    }
    final yen = QuickMoney('JPY');
    expect(yen.parse('490'), 490);
    expect(yen.parse('1.1'), isNull);
    final dinar = QuickMoney('KWD');
    expect(dinar.parse('0.001'), 1);
    expect(dinar.format(18002), '18.002');
  });

  test('each minor unit is allocated once regardless of payer', () {
    for (var n = 2; n <= 20; n++) {
      final names = List.generate(n, (i) => 'Guest $i');
      for (final total in [1, n - 1, n, n + 1, 10000, 987654321001]) {
        for (var payer = 0; payer < n; payer++) {
          final split = QuickSplit(
              total: total, payer: payer, names: names, money: pkr);
          final shares = List.generate(n, split.share);
          expect(shares.reduce((a, b) => a + b), total);
          expect(shares.first - shares.last, inInclusiveRange(0, 1));
          expect(split.reimbursement, total - shares[payer]);
        }
      }
    }
  });

  testWidgets('private flow works without Firebase, including payer and reset',
      (tester) async {
    tester.view.physicalSize = const Size(390, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: splitwizeLightTheme,
      home: const QuickSplitScreen(),
    ));
    final input = find.byKey(const ValueKey('quick-total'));
    await tester.enterText(input, '100');
    await tester.tap(find.byTooltip('Add person'));
    await tester.pumpAndSettle();
    expect(tester.widget<SplitWheel>(find.byType(SplitWheel)).people, 3);
    await tester.ensureVisible(find.text('Guest 1'));
    await tester.tap(find.text('Guest 1'));
    await tester.pumpAndSettle();
    expect(tester.widget<SplitWheel>(find.byType(SplitWheel)).payer, 1);
    final preview = find.text('Preview summary');
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();
    final text = tester.widget<SelectableText>(find.byType(SelectableText)).data!;
    expect(text, contains('Guest 1 paid the bill.'));
    expect(text, contains('Organizer → Guest 1: PKR 33.34'));
    expect(text, contains('Total to reimburse: PKR 66.67'));
    Navigator.pop(tester.element(find.text('Split summary')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Reset split'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    expect(find.text('Guest 2'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('group preview shows exact cent distribution', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: EqualSharePreview(people: 3, total: 100, currency: 'PKR'),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 × ${formatMoney(33.34, 'PKR')}'), findsOneWidget);
    expect(find.textContaining('2 × ${formatMoney(33.33, 'PKR')}'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets('large type on a narrow screen with motion off, dark=$dark',
        (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: dark ? splitwizeDarkTheme : splitwizeLightTheme,
        home: const MediaQuery(
          data: MediaQueryData(
            size: Size(320, 568),
            textScaler: TextScaler.linear(2),
            disableAnimations: true,
          ),
          child: QuickSplitScreen(),
        ),
      ));
      await tester.enterText(find.byType(TextField), '999999.01');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Preview summary'));
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });
  }
}
