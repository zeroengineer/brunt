import 'package:brunt/core/constants.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  test('logging a daily item on a day of last (closed) month books it there and carries balances forward', () async {
    final h = Harness(DateTime(2026, 11, 7));
    final a = await h.standard();
    final bus = await h.dailyTemplate('Bus fare', 4000, a.cash);
    h.now = DateTime(2026, 12, 2);
    await h.engine.ensureCurrent(h.now);
    final months = await h.db.select(h.db.months).get();
    final nov = months.firstWhere((m) => m.yearMonth == '2026-11');
    final dec = months.firstWhere((m) => m.yearMonth == '2026-12');
    expect(nov.status, 'closed');

    Future<int> opening(int monthId) async => (await (h.db.select(h.db.accountMonthBalances)
              ..where((b) => b.monthId.equals(monthId) & b.accountId.equals(a.cash)))
            .getSingle())
        .opening;
    final decOpenBefore = await opening(dec.id);
    final cashBefore = await h.balance(a.cash);

    await h.ledger.logDaily(date: DateTime(2026, 11, 20), templateId: bus, state: DailyLogState.edited, amount: 6000);
    final tx = await (h.db.select(h.db.transactions)..where((t) => t.date.equals('2026-11-20'))).getSingle();
    expect(tx.monthId, nov.id, reason: 'booked in November');
    expect(await h.balance(a.cash), cashBefore - 6000);
    expect(await opening(dec.id), decOpenBefore - 6000, reason: 'December opens lower by the same amount');
    expect(await h.engine.verifyBalances(), 0);

    // undo puts everything back
    await h.ledger.clearDaily(date: DateTime(2026, 11, 20), templateId: bus);
    expect(await h.balance(a.cash), cashBefore);
    expect(await opening(dec.id), decOpenBefore);
    await h.close();
  });
}
