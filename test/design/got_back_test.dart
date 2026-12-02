import 'package:brunt/core/constants.dart';
import 'package:brunt/core/dates.dart';
import 'package:brunt/data/repositories/ledger.dart';
import 'package:brunt/features/accounts/account_detail_screen.dart';
import 'package:brunt/features/add_entry/add_entry_sheet.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widgets_test.dart' show seeded, host, settle;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUpAll(() async {
    final loader = FontLoader('Manrope');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
      loader.addFont(rootBundle.load('assets/fonts/Manrope-$w.ttf'));
    }
    await loader.load();
  });

  setUp(() {
    final v = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    v.physicalSize = const Size(1080, 9000);
    v.devicePixelRatio = 3;
  });

  testWidgets('Got it back: pick one lent entry, partial return lands in the chosen account', (t) async {
    final (s, ids) = (await t.runAsync(seeded))!;
    final today = Dates.day(DateTime.now());
    final lent = (await t.runAsync(() => s.catalog.ensureSystemAccount(AccountType.lent)))!;
    Future<int?> lend(int amt, String note) => t.runAsync(() => s.ledger.add(
        Entry(type: TxType.transfer, amount: amt, date: today, accountId: ids['bank']!, toAccountId: lent, note: note)));
    await lend(150000, 'Lent to Dev');
    await lend(50000, 'Lent to Asha');

    await t.pumpWidget(host(s, AccountDetailScreen(accountId: lent)));
    await settle(t);
    expect(find.text('Owed to you'), findsWidgets);

    await t.tap(find.text('Got it back'));
    await settle(t);
    expect(find.text('Which one came back?'), findsOneWidget);
    // both entries listed separately
    final sheet = find.byType(BottomSheet);
    expect(find.descendant(of: sheet, matching: find.text('Dev')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('Asha')), findsOneWidget);

    await t.tap(find.descendant(of: sheet, matching: find.text('Dev')));
    await settle(t);
    expect(find.text('Got back from Dev'), findsOneWidget);
    expect(find.widgetWithText(TextField, '1500'), findsOneWidget, reason: 'pre-filled with what is owed');

    await t.enterText(find.byType(TextField), '1000');
    await t.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Cash')));
    await t.tap(find.text('Mark as got back'));
    await settle(t);

    final accs = {for (final a in (await t.runAsync(() => s.db.select(s.db.accounts).get()))!) a.id: a.balance};
    expect(accs[lent], 100000, reason: '1500 + 500 lent, 1000 back');
    expect(accs[ids['cash']], 400000);
    final entries = (await t.runAsync(() => s.queries.watchLentEntries(lent).first))!;
    expect(entries.firstWhere((e) => e.name == 'Dev').owed, 50000);
    expect(entries.firstWhere((e) => e.name == 'Asha').owed, 50000);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a lent entry in History offers Got it back for that exact entry', (t) async {
    final (s, ids) = (await t.runAsync(seeded))!;
    final today = Dates.day(DateTime.now());
    final lent = (await t.runAsync(() => s.catalog.ensureSystemAccount(AccountType.lent)))!;
    final txId = (await t.runAsync(() => s.ledger.add(
        Entry(type: TxType.transfer, amount: 30000, date: today, accountId: ids['bank']!, toAccountId: lent, note: 'Lent to Ravi'))))!;
    final tx = (await t.runAsync(() => (s.db.select(s.db.transactions)..where((x) => x.id.equals(txId))).getSingle()))!;

    await t.pumpWidget(host(s, Builder(builder: (c) => TextButton(onPressed: () => showAddEntrySheet(c, existing: tx), child: const Text('open')))));
    await settle(t);
    await t.tap(find.text('open'));
    await settle(t);
    await t.tap(find.text('Got it back'));
    await settle(t);
    expect(find.text('Got back from Ravi'), findsOneWidget);
    await t.tap(find.text('Mark as got back'));
    await settle(t);
    final bal = (await t.runAsync(() => (s.db.select(s.db.accounts)..where((a) => a.id.equals(lent))).getSingle()))!.balance;
    expect(bal, 0);
    expect(find.text('Got it all back from Ravi'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
