import 'package:brunt/core/constants.dart';
import 'package:brunt/data/repositories/ledger.dart';
import 'package:brunt/domain/lent/lent_entries.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  group('notes', () {
    test('lent note: name and due date, rolling into next year', () {
      final p = parseLentNote('Lent to Dev Kumar · back by 3 Jan', DateTime(2026, 12, 20));
      expect(p.name, 'Dev Kumar');
      expect(p.dueBack, DateTime(2027, 1, 3));
      expect(parseLentNote('Lent to Asha', DateTime(2026, 11, 1)).dueBack, isNull);
      expect(parseLentNote(null, DateTime(2026, 11, 1)).name, 'Someone');
    });

    test('back note: name and linked entry', () {
      final p = parseBackNote(gotBackNote('Dev', 42));
      expect(p.name, 'Dev');
      expect(p.lentTxId, 42);
      expect(parseBackNote('Got back from Asha').lentTxId, isNull);
      expect(parseBackNote(null).name, isNull);
    });
  });

  test('each loan is settled separately; untagged returns go oldest-first', () async {
    final h = Harness(DateTime(2026, 11, 7));
    final a = await h.standard();
    final lent = await h.catalog.ensureSystemAccount(AccountType.lent);
    Future<int> lend(int amt, String note, DateTime d) =>
        h.ledger.add(Entry(type: TxType.transfer, amount: amt, date: d, accountId: a.bank, toAccountId: lent, note: note));
    final dev1 = await lend(150000, 'Lent to Dev · back by 20 Nov', DateTime(2026, 11, 3));
    final dev2 = await lend(80000, 'Lent to Dev · back by 30 Nov', DateTime(2026, 11, 5));
    final asha = await lend(50000, 'Lent to Asha · back by 1 Dec', DateTime(2026, 11, 6));

    // Got 1000 back on Dev's first loan only.
    await h.ledger.add(Entry(type: TxType.transfer, amount: 100000, date: h.now, accountId: lent, toAccountId: a.cash, note: gotBackNote('Dev', dev1)));
    var e = {for (final x in await h.queries.watchLentEntries(lent).first) x.txId: x};
    expect(e.length, 3);
    expect(e[dev1]!.owed, 50000);
    expect(e[dev2]!.owed, 80000);
    expect(e[asha]!.owed, 50000);
    expect(e[dev1]!.dueBack, DateTime(2026, 11, 20));
    expect(e[dev1]!.isOverdue(DateTime(2026, 11, 21)), isTrue);

    // Asha pays all back: settled.
    await h.ledger.add(Entry(type: TxType.transfer, amount: 50000, date: h.now, accountId: lent, toAccountId: a.bank, note: gotBackNote('Asha', asha)));
    e = {for (final x in await h.queries.watchLentEntries(lent).first) x.txId: x};
    expect(e[asha]!.settled, isTrue);

    // An old-style untagged return of 600 (as the generic transfer sheet made) fills Dev's oldest first.
    await h.ledger.add(Entry(type: TxType.transfer, amount: 60000, date: h.now, accountId: lent, toAccountId: a.cash));
    e = {for (final x in await h.queries.watchLentEntries(lent).first) x.txId: x};
    expect(e[dev1]!.settled, isTrue);
    expect(e[dev2]!.owed, 70000);
    expect(await h.balance(lent), 70000, reason: 'account balance matches what is still owed');
    await h.close();
  });
}
