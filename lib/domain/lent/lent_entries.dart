/// Lent-out bookkeeping without extra tables: each transfer *into* the Lent out account
/// is one lent entry; each transfer *out of* it is money coming back. A return made from
/// "Got it back" carries `#<lent transaction id>` in its note, so it settles that exact entry.
library;

/// One movement on the Lent out account, already read from the ledger.
class LentMove {
  const LentMove({required this.txId, required this.amount, required this.date, required this.note, required this.incoming, this.otherAccountId});

  final int txId;

  /// Paise, always positive.
  final int amount;
  final DateTime date;
  final String? note;

  /// True for money lent (into Lent out), false for money back (out of Lent out).
  final bool incoming;

  /// The account the money left from (lent) or went into (returned).
  final int? otherAccountId;
}

/// A single loan you gave, and how much of it is still owed.
class LentEntry {
  LentEntry({required this.txId, required this.name, required this.amount, required this.lentOn, this.dueBack, this.fromAccountId});

  final int txId;
  final String name;
  final int amount;
  final DateTime lentOn;
  final DateTime? dueBack;

  /// The account the money was lent from (the default place for it to come back to).
  final int? fromAccountId;
  int returned = 0;

  int get owed => amount - returned;
  bool get settled => owed <= 0;
  bool isOverdue(DateTime today) => !settled && dueBack != null && dueBack!.isBefore(today);
}

const _months = {'Jan': 1, 'Feb': 2, 'Mar': 3, 'Apr': 4, 'May': 5, 'Jun': 6, 'Jul': 7, 'Aug': 8, 'Sep': 9, 'Oct': 10, 'Nov': 11, 'Dec': 12};
final _lentNote = RegExp(r'^Lent to (.+?)(?: · back by (\d{1,2}) ([A-Z][a-z]{2}))?$');
final _backNote = RegExp(r'^Got back from (.+?)(?: · #(\d+))?$');

/// Note written on a return made through "Got it back".
String gotBackNote(String name, int lentTxId) => 'Got back from $name · #$lentTxId';

/// Reads `Lent to Dev · back by 3 Dec` → name and due date (first such date on/after [lentOn]).
({String name, DateTime? dueBack}) parseLentNote(String? note, DateTime lentOn) {
  final m = _lentNote.firstMatch(note?.trim() ?? '');
  if (m == null) {
    final n = note?.trim() ?? '';
    return (name: n.isEmpty ? 'Someone' : n, dueBack: null);
  }
  DateTime? due;
  final day = int.tryParse(m.group(2) ?? '');
  final month = _months[m.group(3)];
  if (day != null && month != null) {
    due = DateTime(lentOn.year, month, day);
    if (due.isBefore(lentOn)) due = DateTime(lentOn.year + 1, month, day);
  }
  return (name: m.group(1)!, dueBack: due);
}

/// Reads `Got back from Dev · #42` → name and the lent transaction id it settles.
({String? name, int? lentTxId}) parseBackNote(String? note) {
  final m = _backNote.firstMatch(note?.trim() ?? '');
  if (m == null) return (name: null, lentTxId: null);
  return (name: m.group(1), lentTxId: int.tryParse(m.group(2) ?? ''));
}

/// Builds the lent entries (oldest first) and applies every return to them.
/// Tagged returns settle their entry; untagged ones (older generic transfers) go oldest-first
/// to the same person's entries, then to the oldest entries overall.
List<LentEntry> buildLentEntries(List<LentMove> moves) {
  final sorted = [...moves]
    ..sort((a, b) {
      final c = a.date.compareTo(b.date);
      return c != 0 ? c : a.txId.compareTo(b.txId);
    });
  final entries = <LentEntry>[
    for (final m in sorted.where((m) => m.incoming))
      () {
        final p = parseLentNote(m.note, m.date);
        return LentEntry(txId: m.txId, name: p.name, amount: m.amount, lentOn: m.date, dueBack: p.dueBack, fromAccountId: m.otherAccountId);
      }(),
  ];
  final byId = {for (final e in entries) e.txId: e};

  int fill(Iterable<LentEntry> targets, int left) {
    for (final e in targets) {
      if (left <= 0) break;
      final take = e.owed < left ? e.owed : left;
      if (take <= 0) continue;
      e.returned += take;
      left -= take;
    }
    return left;
  }

  final untagged = <(String?, int)>[];
  for (final m in sorted.where((m) => !m.incoming)) {
    final p = parseBackNote(m.note);
    final target = p.lentTxId == null ? null : byId[p.lentTxId];
    if (target != null) {
      target.returned += m.amount;
    } else {
      untagged.add((p.name, m.amount));
    }
  }
  for (final (name, amount) in untagged) {
    var left = amount;
    if (name != null) left = fill(entries.where((e) => e.name.toLowerCase() == name.toLowerCase()), left);
    fill(entries, left);
  }
  return entries;
}
