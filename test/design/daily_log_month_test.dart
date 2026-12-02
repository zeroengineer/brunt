import 'package:brunt/app/session.dart';
import 'package:brunt/core/constants.dart';
import 'package:brunt/core/dates.dart';
import 'package:brunt/data/db/database.dart';
import 'package:brunt/features/daily_log/daily_log_screen.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widgets_test.dart' show host, settle;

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

  testWidgets('daily log: switch to last month and log a day there', (t) async {
    final today = Dates.day(DateTime.now());
    final thisYm = Dates.yearMonth(today);
    final lastYm = Dates.prevYearMonth(thisYm);
    final lastMonthDay = DateTime(today.year, today.month - 1, 10);

    final (s, cash, bus) = (await t.runAsync(() async {
      final s = Session(AppDatabase(NativeDatabase.memory()));
      await s.settings.setInt(SettingKeys.salaryAmount, 5000000);
      await s.settings.set(SettingKeys.onboardedAt, Dates.iso(Dates.firstOfYearMonth(lastYm)));
      await s.engine.createFirstMonth(lastMonthDay);
      final cash = await s.catalog.createAccount(name: 'Cash', type: AccountType.cash, startingBalance: 300000);
      final cats = {for (final c in await s.db.select(s.db.categories).get()) c.name: c.id};
      final bus = await s.catalog.createTemplate(TemplatesCompanion.insert(
        categoryId: cats['Transport']!,
        name: 'Bus fare',
        defaultAmount: 4000,
        defaultAccountId: Value(cash),
        frequency: const Value('daily'),
      ));
      await s.engine.ensureCurrent(today);
      return (s, cash, bus);
    }))!;

    await t.pumpWidget(host(s, const DailyLogScreen()));
    await settle(t);
    expect(find.text(Dates.monthLabel(thisYm)), findsOneWidget);

    await t.tap(find.byTooltip('Previous month'));
    await settle(t);
    expect(find.text(Dates.monthLabel(lastYm)), findsOneWidget);
    final lastDay = Dates.lastOfMonth(Dates.firstOfYearMonth(lastYm));
    expect(find.text(Dates.short(lastDay)), findsOneWidget, reason: 'opens on the last day of last month');

    await t.tap(find.text('As usual'));
    await settle(t);
    final logs = (await t.runAsync(() => s.db.select(s.db.dailyLogs).get()))!;
    expect(logs.single.date, Dates.iso(lastDay));
    expect(logs.single.templateId, bus);
    final tx = (await t.runAsync(() => s.db.select(s.db.transactions).get()))!.single;
    final months = (await t.runAsync(() => s.db.select(s.db.months).get()))!;
    expect(months.firstWhere((m) => m.id == tx.monthId).yearMonth, lastYm);
    final bal = (await t.runAsync(() => (s.db.select(s.db.accounts)..where((a) => a.id.equals(cash))).getSingle()))!.balance;
    expect(bal, 296000);

    await t.tap(find.byTooltip('Next month'));
    await settle(t);
    expect(find.text(Dates.monthLabel(thisYm)), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
