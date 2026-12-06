import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/operators/operator_models.dart';
import '../../domain/home/home_v3_stories.dart' show AppLayout;
import '../layouts_v3/settings_profile/layouts_v3.dart' show AppLayoutBuilder, LayoutBandV3, BoldCardHeaderV3;

// v3.62 operator trips: small shared pieces (canvases Operator_Page_Bold / _Calm, Operator_Trip_*).

/// Bold or Calm, from the rider's layout (Calm while the new layouts are off).
class OperatorLayout extends StatelessWidget {
  const OperatorLayout({super.key, required this.builder});
  final Widget Function(BuildContext context, bool bold) builder;
  @override
  Widget build(BuildContext context) => AppLayoutBuilder(builder: (ctx, l) => builder(ctx, l == AppLayout.bold));
}

/// A section: Bold = a card with an icon header; Calm = a quiet band and the body.
List<Widget> operatorSection(bool bold, IconData icon, String title, List<Widget> body, {Key? key}) => [
      const SizedBox(height: 8),
      if (bold) BoldCardHeaderV3(key: key, icon: icon, title: title) else LayoutBandV3(title, key: key),
      if (bold) DsCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body)) else ...body,
    ];

/// The square logo badge (initials on the brand colour) with the verified tick.
class OperatorBadge extends StatelessWidget {
  const OperatorBadge({super.key, required this.op, this.size = 48});
  final OperatorBrief op;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
        label: op.verified ? '${op.name}, verified business' : op.name,
        excludeSemantics: true,
        child: SizedBox(
          width: size + 6,
          height: size + 6,
          child: Stack(children: [
            Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: AppTheme.primary, borderRadius: BorderRadius.circular(Radii.md)),
              child: Text(op.initials, style: AppText.title.copyWith(color: AppTheme.onPrimary, fontWeight: FontWeight.w800, fontSize: size * 0.36)),
            ),
            if (op.verified)
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  decoration: BoxDecoration(color: AppTheme.card, shape: BoxShape.circle),
                  padding: const EdgeInsets.all(1),
                  child: Icon(Icons.verified_rounded, size: 18, color: AppTheme.success),
                ),
              ),
          ]),
        ),
      );
}

/// One line with a leading icon (crew, safety, facts).
class OperatorLine extends StatelessWidget {
  const OperatorLine({super.key, required this.icon, required this.text, this.sub, this.color});
  final IconData icon;
  final String text;
  final String? sub;
  final Color? color;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: color ?? AppTheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(text, style: AppText.body),
              if (sub != null && sub!.isNotEmpty) Text(sub!, style: AppText.label.copyWith(color: AppTheme.text2)),
            ]),
          ),
        ]),
      );
}

/// The neutral arrangements line. Plain text on purpose: never a link, a button or anything tappable (owner,
/// 6 Dec 2026: no payments anywhere; CoRoute does not take part in arrangements).
class OperatorArrangementsLine extends StatelessWidget {
  const OperatorArrangementsLine({super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(OperatorWords.arrangementsLine, key: const Key('op_arrangements_line'), style: AppText.body.copyWith(color: AppTheme.text2, fontStyle: FontStyle.italic)),
      );
}

/// A full-width 48 dp text action (report, small links).
class OperatorTextAction extends StatelessWidget {
  const OperatorTextAction({super.key, required this.icon, required this.label, required this.onPressed, this.color});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: onPressed,
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: Icon(icon, color: color ?? AppTheme.text2),
          label: Text(label, style: AppText.label.copyWith(color: color ?? AppTheme.text2)),
        ),
      );
}

/// The report sheet (reasons of the gateway; private to CoRoute).
class OperatorReportSheet extends StatefulWidget {
  const OperatorReportSheet({super.key, required this.what});
  final String what;

  static Future<(String, String)?> show(BuildContext context, {String what = 'this trip'}) =>
      showAppSheet<(String, String)>(context, isScrollControlled: true, title: 'Report $what', builder: (_) => OperatorReportSheet(what: what));

  @override
  State<OperatorReportSheet> createState() => _OperatorReportSheetState();
}

class _OperatorReportSheetState extends State<OperatorReportSheet> {
  String? _reason;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
        Text('Reports are private. The operator does not see who reported.', style: AppText.body.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 8),
        RadioGroup<String>(
          groupValue: _reason,
          onChanged: (v) => setState(() => _reason = v),
          child: Column(children: [
            for (final e in OperatorWords.reportReasons.entries)
              RadioListTile<String>(key: Key('op_report_${e.key}'), value: e.key, title: Text(e.value, style: AppText.body), contentPadding: EdgeInsets.zero),
          ]),
        ),
        TextField(controller: _note, maxLength: 300, maxLines: 3, decoration: const InputDecoration(labelText: 'What happened (optional)')),
        const SizedBox(height: 8),
        DsButton(key: const Key('op_report_send'), label: 'Send report', onPressed: _reason == null ? null : () => Navigator.of(context).pop((_reason!, _note.text))),
      ]);
}
