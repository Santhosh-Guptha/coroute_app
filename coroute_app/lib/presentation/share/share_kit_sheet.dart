import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/share_kit_service.dart';
import '../../domain/share/share_kit_messages.dart';
import '../../domain/share/share_kit_models.dart';
import '../invite_share_v362/inv_widgets_v362.dart'; // v3.62 wave 4
import '../invite_share_v362/share_studio_screen.dart';
import '../invite_share_v362/studio_sources_v362.dart';
import 'share_card_renderers.dart';

/// Unified Share Kit preview sheet matching `docs/design/share_kit/ShareSheet.dc.html`.
Future<void> showShareKitSheet(
  BuildContext context, {
  required ShareItemPayload payload,
  Uint8List? initialPngBytes,
  VoidCallback? onCustomize,
}) {
  // v3.62 wave 4: with `redesignV362` on, planned trips, clubs and ride reports open the card studio (Share_Editor);
  // it captures its own card and sends it through ShareKitService.share. Live ride invites (cockpit), friend
  // invites, badges and the Guardian link (text only, never an image) keep this sheet. Off, this sheet unchanged.
  const studioKinds = {ShareItemKind.plannedTrip, ShareItemKind.clubInvite, ShareItemKind.rideReport};
  if (initialPngBytes == null && studioKinds.contains(payload.kind) && invV362OnNow(context)) {
    return ShareStudioScreen.open(context, StudioInput.fromPayload(payload));
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => ShareKitSheet(
      payload: payload,
      initialPngBytes: initialPngBytes,
      onCustomize: onCustomize,
    ),
  );
}

class ShareKitSheet extends StatefulWidget {
  final ShareItemPayload payload;
  final Uint8List? initialPngBytes;
  final VoidCallback? onCustomize;

  const ShareKitSheet({
    super.key,
    required this.payload,
    this.initialPngBytes,
    this.onCustomize,
  });

  @override
  State<ShareKitSheet> createState() => _ShareKitSheetState();
}

class _ShareKitSheetState extends State<ShareKitSheet> {
  final _cardBoundaryKey = GlobalKey();
  late ShareLanguage _lang;
  late ShareCardSize _size;
  late TextEditingController _msgCtl;
  bool _editing = false;
  bool _busy = false;
  Uint8List? _cachedPng;

  @override
  void initState() {
    super.initState();
    final svc = context.read<ShareKitService?>();
    _lang = svc?.language ?? ShareLanguage.en;
    _size = widget.payload.cardConfig?.size ?? ShareCardSize.square;
    _cachedPng = widget.initialPngBytes;
    _msgCtl = TextEditingController(text: ShareKitMessages.format(widget.payload, lang: _lang));
  }

  @override
  void dispose() {
    _msgCtl.dispose();
    super.dispose();
  }

  void _setLang(ShareLanguage next) {
    setState(() {
      _lang = next;
      _msgCtl.text = ShareKitMessages.format(widget.payload, lang: next);
    });
    context.read<ShareKitService?>()?.setLanguage(next);
  }

  void _setSize(ShareCardSize next) {
    if (_size == next) return;
    setState(() {
      _size = next;
      _cachedPng = null;
    });
  }

  Future<void> _openEmailInviteDialog() async {
    final svc = context.read<ShareKitService?>();
    if (svc == null) return;
    final ctl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text('Invite by e-mail', style: TextStyle(color: AppTheme.text, fontWeight: FontWeight.w700)),
        content: TextField(
          key: const Key('share_email_invite_input'),
          controller: ctl,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(
            hintText: 'rider@example.com, friend@example.com',
            labelText: 'Recipient e-mail(s)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('share_email_invite_send_btn'),
            onPressed: () => Navigator.of(ctx).pop(ctl.text),
            child: const Text('Send e-mail'),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (raw == null || !mounted) return;
    final emails = raw
        .split(RegExp(r'[,;\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (emails.isEmpty) return;
    setState(() => _busy = true);
    try {
      final res = await svc.sendEmailInvite(payload: widget.payload, emails: emails, lang: _lang);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(res.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendShare() async {
    if (_busy) return;
    final box = context.findRenderObject() as RenderBox?;
    final originRect = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    setState(() => _busy = true);
    try {
      final svc = context.read<ShareKitService?>() ?? ShareKitService();
      Uint8List? bytes;
      if (widget.payload.allowImage) {
        bytes = _cachedPng ??
            await svc.captureBoundaryPng(_cardBoundaryKey, targetWidthPx: _size.widthPx);
      }
      await svc.share(
        widget.payload,
        customText: _msgCtl.text,
        pngBytes: bytes,
        sharePositionOrigin: originRect,
      );
      if (mounted) Navigator.of(context).maybePop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyLink() async {
    final target = widget.payload.link.trim().isNotEmpty ? widget.payload.link.trim() : _msgCtl.text.trim();
    await Clipboard.setData(ClipboardData(text: target));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Link copied'), behavior: SnackBarBehavior.floating),
    );
  }

  void _showQrModal() {
    final qrTarget = widget.payload.link.trim().isNotEmpty ? widget.payload.link.trim() : widget.payload.code;
    if (qrTarget.isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(widget.payload.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrCodeWidget(data: qrTarget, size: 220),
            if (widget.payload.code.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Code ${widget.payload.code}',
                style: AppText.headline.copyWith(fontSize: 20, letterSpacing: 1.5),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close')),
        ],
      ),
    );
  }

  String _sheetTitle() => switch (widget.payload.kind) {
        ShareItemKind.rideInvite => 'Share ride invite',
        ShareItemKind.plannedTrip => 'Share planned ride',
        ShareItemKind.friendInvite => 'Share friend invite',
        ShareItemKind.clubInvite => 'Share club invite',
        ShareItemKind.guardianLive => 'Share Guardian link',
        ShareItemKind.rideReport => 'Share ride card',
        ShareItemKind.badge => 'Share milestone',
      };

  @override
  Widget build(BuildContext context) {
    final allowImg = widget.payload.allowImage;
    final hasQr = widget.payload.link.trim().isNotEmpty && allowImg &&
        (widget.payload.kind == ShareItemKind.rideInvite ||
            widget.payload.kind == ShareItemKind.plannedTrip ||
            widget.payload.kind == ShareItemKind.clubInvite);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 5,
              decoration: BoxDecoration(
                color: AppTheme.border2,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  _sheetTitle(),
                  style: AppText.headline.copyWith(fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
              Text(
                allowImg ? 'Image + message' : 'Text only',
                style: AppText.caption.copyWith(color: AppTheme.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (allowImg) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    width: 120,
                    height: _size == ShareCardSize.story ? 213 : 120,
                    child: RepaintBoundary(
                      key: _cardBoundaryKey,
                      child: ShareArtworkForPayload(payload: widget.payload, size: _size),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ] else ...[
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: AppTheme.primarySoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(Icons.shield_outlined, size: 34, color: AppTheme.accentText),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.bg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: _editing
                      ? TextField(
                          key: const Key('share_sheet_edit_msg'),
                          controller: _msgCtl,
                          maxLines: 5,
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            isDense: true,
                          ),
                        )
                      : Text(
                          _msgCtl.text,
                          style: AppText.body.copyWith(fontSize: 14, height: 1.45),
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final lang in ShareLanguage.values)
                      ChoiceChip(
                        key: Key('share_lang_${lang.code}'),
                        label: Text(lang.label),
                        selected: _lang == lang,
                        onSelected: (_) => _setLang(lang),
                      ),
                  ],
                ),
              ),
              TextButton(
                key: const Key('share_edit_toggle'),
                onPressed: () => setState(() => _editing = !_editing),
                child: Text(_editing ? 'Done' : 'Edit message'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 64,
                  child: FilledButton(
                    key: const Key('share_whatsapp_btn'),
                    onPressed: _busy ? null : _sendShare,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.success,
                      foregroundColor: AppTheme.onPrimary,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('WhatsApp', maxLines: 1, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 64,
                  child: OutlinedButton(
                    key: const Key('share_copy_btn'),
                    onPressed: _busy ? null : _copyLink,
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Copy link', maxLines: 1, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 64,
                  child: OutlinedButton(
                    key: const Key('share_more_btn'),
                    onPressed: _busy ? null : _sendShare,
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('More', maxLines: 1, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (widget.payload.canEmailInvite &&
              (context.watch<ShareKitService?>()?.enabled ?? false) &&
              (context.watch<ShareKitService?>()?.brandedEmailsEnabled ?? false)) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('share_email_invite_btn'),
                icon: const Icon(Icons.email_outlined, size: 18),
                label: const Text('Invite by e-mail'),
                onPressed: _busy ? null : _openEmailInviteDialog,
              ),
            ),
          ],
          if (allowImg) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    label: const Center(child: Text('Story size')),
                    selected: _size == ShareCardSize.story,
                    onSelected: (_) => _setSize(ShareCardSize.story),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    label: const Center(child: Text('Square')),
                    selected: _size == ShareCardSize.square,
                    onSelected: (_) => _setSize(ShareCardSize.square),
                  ),
                ),
                if (hasQr) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: ActionChip(
                      key: const Key('share_show_qr_btn'),
                      label: const Center(child: Text('Show QR')),
                      onPressed: _showQrModal,
                    ),
                  ),
                ] else if (widget.onCustomize != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: ActionChip(
                      key: const Key('share_customize_btn'),
                      label: const Center(child: Text('Customize')),
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onCustomize!();
                      },
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
