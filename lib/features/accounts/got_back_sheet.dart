import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/providers.dart';
import '../../core/constants.dart';
import '../../core/dates.dart';
import '../../core/money.dart';
import '../../data/db/database.dart';
import '../../data/repositories/ledger.dart';
import '../../design/design.dart';
import '../../domain/lent/lent_entries.dart';
import '../common/pickers.dart';

/// Every loan given from the Lent out account [lentId], oldest first.
final lentEntriesProvider = StreamProvider.family<List<LentEntry>, int>((ref, lentId) {
  final s = ref.watch(sessionProvider);
  return s == null ? const Stream.empty() : s.queries.watchLentEntries(lentId);
});

/// "Got it back": pick which lent-out entry came back, then how much and into which account.
/// Pass [entryTxId] to open straight on one entry.
Future<void> showGotBackSheet(BuildContext context, {required int lentId, int? entryTxId}) => showBruntSheet<void>(
  context,
  builder: (_) => GotBackSheet(lentId: lentId, entryTxId: entryTxId),
);

class GotBackSheet extends ConsumerStatefulWidget {
  const GotBackSheet({super.key, required this.lentId, this.entryTxId});
  final int lentId;
  final int? entryTxId;

  @override
  ConsumerState<GotBackSheet> createState() => _GotBackSheetState();
}

class _GotBackSheetState extends ConsumerState<GotBackSheet> {
  int? _picked;
  final _amount = TextEditingController();
  int? _into;
  DateTime _date = Dates.day(DateTime.now());
  bool _showSettled = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _picked = widget.entryTxId;
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _pick(LentEntry e, List<AccountRow> into) {
    setState(() {
      _picked = e.txId;
      _amount.text = rupeesText(e.owed);
      _into = into.any((a) => a.id == e.fromAccountId) ? e.fromAccountId : into.firstOrNull?.id;
    });
  }

  Future<void> _save(LentEntry e) async {
    final s = ref.read(sessionProvider);
    if (s == null) return;
    final amt = Money.parse(_amount.text);
    if (amt == null || amt <= 0) return toast(context, 'Enter an amount', error: true);
    if (amt > e.owed) return toast(context, '${e.name} owes only ${Money.format(e.owed)} on this', error: true);
    if (_into == null) return toast(context, 'Pick the account it came into', error: true);
    setState(() => _busy = true);
    try {
      await s.ledger.add(
        Entry(type: TxType.transfer, amount: amt, date: _date, accountId: widget.lentId, toAccountId: _into!, note: gotBackNote(e.name, e.txId)),
      );
      if (mounted) {
        Navigator.pop(context);
        toast(context, amt == e.owed ? 'Got it all back from ${e.name}' : 'Got ${Money.format(amt)} back from ${e.name}');
      }
    } on LedgerException catch (err) {
      if (mounted) toast(context, err.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(lentEntriesProvider(widget.lentId)).value;
    final into = (ref.watch(accountsProvider).value ?? const <AccountRow>[])
        .where((a) => !AccountType.of(a.type).isSystem && !AccountType.of(a.type).isLiability)
        .toList();
    if (entries == null) return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));

    final picked = entries.where((e) => e.txId == _picked).firstOrNull;
    if (picked != null) {
      // opened straight on an entry: fill the form once the data is in
      if (_amount.text.isEmpty && _into == null) {
        _amount.text = rupeesText(picked.owed);
        _into = into.any((a) => a.id == picked.fromAccountId) ? picked.fromAccountId : into.firstOrNull?.id;
      }
      return _form(picked, into, canGoBack: widget.entryTxId == null);
    }
    return _list(entries, into);
  }

  Widget _list(List<LentEntry> entries, List<AccountRow> into) {
    final today = Dates.day(DateTime.now());
    final open = entries.where((e) => !e.settled).toList();
    final settled = entries.where((e) => e.settled).toList().reversed.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Got it back', style: BText.h2),
        const SizedBox(height: 4),
        Text(open.isEmpty ? 'Nobody owes you anything right now.' : 'Which one came back?', style: BText.caption),
        const SizedBox(height: 16),
        for (final e in open) _EntryCard(entry: e, today: today, onTap: () => _pick(e, into)),
        if (settled.isNotEmpty) ...[
          TextButton.icon(
            onPressed: () => setState(() => _showSettled = !_showSettled),
            icon: Icon(_showSettled ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
            label: Text(_showSettled ? 'Hide settled' : 'Show settled (${settled.length})'),
          ),
          if (_showSettled)
            for (final e in settled) _EntryCard(entry: e, today: today),
        ],
      ],
    );
  }

  Widget _form(LentEntry e, List<AccountRow> into, {required bool canGoBack}) {
    final today = Dates.day(DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (canGoBack)
              IconButton(
                tooltip: 'Back',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() {
                  _picked = null;
                  _amount.clear();
                  _into = null;
                }),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
            Expanded(child: Text('Got back from ${e.name}', style: BText.h2)),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Lent ${Money.format(e.amount)} on ${Dates.short(e.lentOn)}'
          '${e.returned > 0 ? ' · ${Money.format(e.returned)} already back' : ''} · ${Money.format(e.owed)} still owed',
          style: BText.caption,
        ),
        const SizedBox(height: 18),
        BField.amount(label: 'Amount received', controller: _amount),
        const SizedBox(height: 14),
        const Text('Came into', style: BText.caption),
        const SizedBox(height: 8),
        ChoicePills<int>(wrap: true, items: accountItems(into), selected: _into, onChanged: (v) => setState(() => _into = v)),
        const SizedBox(height: 10),
        InkWell(
          onTap: () async {
            final d = await pickDay(context, initial: _date, first: e.lentOn, last: today);
            if (d != null) setState(() => _date = d);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const Icon(LucideIcons.calendar, size: 18, color: BColors.primaryLight),
                const SizedBox(width: 10),
                Text(DateUtils.isSameDay(_date, today) ? 'Today' : '${Dates.short(_date)} ${_date.year}', style: BText.body),
                const Spacer(),
                const Icon(Icons.chevron_right_rounded, color: BColors.textMuted),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        PillButton(label: 'Mark as got back', icon: LucideIcons.check, expand: true, busy: _busy, onPressed: () => _save(e)),
      ],
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({required this.entry, required this.today, this.onTap});
  final LentEntry entry;
  final DateTime today;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final overdue = e.isOverdue(today);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(14),
        borderColor: overdue ? BColors.warning.withValues(alpha: 0.4) : null,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.name, style: BText.body.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                    ['Lent ${Money.format(e.amount)} on ${Dates.short(e.lentOn)}', if (e.dueBack != null) 'due ${Dates.short(e.dueBack!)}'].join(' · '),
                    style: BText.caption,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(e.settled ? '—' : Money.format(e.owed), style: BText.amount(size: 16, color: e.settled ? BColors.textMuted : BColors.text)),
                const SizedBox(height: 4),
                if (e.settled)
                  const StatusChip(ChipStatus.paid, label: 'Settled')
                else if (overdue)
                  const StatusChip(ChipStatus.overdue, label: 'Overdue')
                else
                  Text(e.returned > 0 ? 'still owed' : 'owed', style: BText.caption.copyWith(fontSize: 11)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
