import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart';
import '../../../domain/ride/arrival_board.dart';

/// v3.57.7 "Who's on the way" in the cockpit (design boards 8 and 9): the destination of a destination ride, or the
/// meeting point while a meet-up gathers. Collapsed it is one line (my ETA, how many arrived); a tap opens every
/// rider's ETA. The host / ride head gets "Everyone's here, ride" while gathering.
class ArrivalBoardCard extends StatefulWidget {
  final String title;
  final String badge;
  final List<ArrivalRow> rows;
  final String note;
  final bool canStart;
  final dynamic Function()? onStart;
  const ArrivalBoardCard({super.key, required this.title, required this.badge, required this.rows, this.note = '', this.canStart = false, this.onStart});

  @override
  State<ArrivalBoardCard> createState() => _ArrivalBoardCardState();
}

class _ArrivalBoardCardState extends State<ArrivalBoardCard> {
  bool _open = false;
  bool _starting = false;

  static String _clock(int ms) => DateFormat('h:mm a').format(DateTime.fromMillisecondsSinceEpoch(ms));

  Future<void> _start() async {
    final f = widget.onStart;
    if (f == null || _starting) return;
    setState(() => _starting = true);
    try {
      final r = f();
      if (r is Future) await r;
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final me = rows.where((r) => r.isMe).firstOrNull;
    final mine = me == null
        ? ''
        : switch (me.state) {
            ArrivalState.arrived => 'you are there',
            ArrivalState.riding => 'you: ${me.etaLabel}',
            ArrivalState.notStarted => '',
          };
    final summary = [ArrivalBoard.summary(rows), if (mine.isNotEmpty) mine].where((x) => x.isNotEmpty).join(' · ');
    return Container(
      key: const Key('arrival_board'),
      decoration: BoxDecoration(
        color: AppTheme.card.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.brand.withValues(alpha: 0.7), width: 1.5),
        boxShadow: dsFloatingShadow(),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => setState(() => _open = !_open),
          child: Semantics(
            button: true,
            expanded: _open,
            label: "${widget.title}. $summary. ${_open ? 'Hide' : 'Show'} who's on the way",
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              child: Row(children: [
                Icon(Icons.flag_circle_rounded, color: AppTheme.accentText, size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Row(children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                        decoration: BoxDecoration(color: AppTheme.primarySoft, borderRadius: BorderRadius.circular(6)),
                        child: Text(widget.badge, style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppTheme.primary)),
                      ),
                      const SizedBox(width: 6),
                      Expanded(child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
                    ]),
                    Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label),
                  ]),
                ),
                Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppTheme.muted),
              ]),
            ),
          ),
        ),
        if (_open) ...[
          Divider(height: 1, color: AppTheme.border),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4), children: [
              for (final r in rows)
                SizedBox(
                  height: 52,
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(r.name, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                        Text(
                          r.detail(_clock),
                          style: AppText.caption.copyWith(color: r.state == ArrivalState.arrived ? AppTheme.success : (r.state == ArrivalState.notStarted ? AppTheme.warnText : AppTheme.text2)),
                        ),
                      ]),
                    ),
                    if (r.state == ArrivalState.arrived) Icon(Icons.check_rounded, color: AppTheme.success) else Text(r.etaLabel, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                  ]),
                ),
              if (widget.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4, bottom: 8), child: Text(widget.note, style: AppText.caption)),
            ]),
          ),
        ],
        if (widget.canStart)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            child: FilledButton.icon(
              key: const Key('arrival_board_start'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), backgroundColor: AppTheme.brand),
              onPressed: widget.onStart == null || _starting ? null : _start,
              icon: const Icon(Icons.groups_rounded),
              label: Text(_starting ? 'Starting…' : "Everyone's here, ride"),
            ),
          ),
      ]),
    );
  }
}
