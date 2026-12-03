part of 'ride_start_view.dart';

// v3.62 wave 4 join with a code (design canvas "CoRoute v3.62 Redesign", board Invite_JoinWithCode), behind
// `redesignV362`. Layout only: the six boxes fill the same controller and "Join ride" runs the same [_join] as the old
// sheet, so every check stays as it was (safety details, phone check, bike, join approval and its waiting screen, a
// planned trip opening its invitation, the e-mail check). The board's "Scan the QR" needs a scanner the app does not
// have yet, so it is not drawn.

extension _JoinCodeV362 on _JoinRideSheetState {
  // The code boxes and the Join button follow the controller (no setState from outside the State class).
  Widget buildV362(BuildContext context) => ValueListenableBuilder<TextEditingValue>(valueListenable: _code, builder: (ctx, _, _) => _v362Body(context));

  Widget _v362Body(BuildContext context) {
    final auth = context.watch<AuthService>();
    final needsProfile = RideStartView._needsProfile(auth);
    final err = _error;
    final convoy = context.read<ConvoyService>();
    final outcome = err == null ? null : JoinOutcomes.of(convoy.lastErrorCode, err);
    final boxes = JoinCode.boxes(_code.text);
    final complete = JoinCode.complete(_code.text);
    return SingleChildScrollView(
      key: const Key('join_code_v362'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text('Got a code to ride?', style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
        Text('Enter the code your group shared with you.', style: AppText.body.copyWith(color: AppTheme.text2)),
        const SizedBox(height: Space.s16),
        if (needsProfile) ...[
          RideAlert(
            tier: AlertTier.important,
            title: 'Add your safety details to join',
            message: 'Your group needs your phone number and an emergency contact.',
            actionLabel: 'Add details',
            onAction: () => RideStartView.openProfile(context),
          ),
          const SizedBox(height: Space.s16),
        ],
        Text('RIDE CODE · 6 LETTERS AND NUMBERS', style: AppText.caption.copyWith(fontWeight: FontWeight.w800, letterSpacing: 0.8)),
        const SizedBox(height: 6),
        // The boxes show the code; the field on top takes the typing (one field, so TalkBack reads one code).
        Stack(children: [
          Row(children: [
            for (var i = 0; i < JoinCode.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppTheme.card,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: i == _code.text.length.clamp(0, JoinCode.length - 1) ? AppTheme.accentText : AppTheme.border, width: 2),
                  ),
                  child: ExcludeSemantics(child: FittedBox(fit: BoxFit.scaleDown, child: Text(boxes[i], style: AppText.title.copyWith(fontWeight: FontWeight.w800)))),
                ),
              ),
            ],
          ]),
          Positioned.fill(
            child: Opacity(
              opacity: 0.01,
              child: TextField(
                key: const Key('join_code_field_v362'),
                controller: _code,
                enabled: !_busy,
                autofocus: !needsProfile && (widget.initialCode ?? '').isEmpty,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [_JoinCodeFormatter()],
                textInputAction: TextInputAction.go,
                showCursor: false,
                decoration: const InputDecoration(border: InputBorder.none, labelText: 'Ride code, 6 letters and numbers'),
                onSubmitted: (_) {
                  if (!_busy && !needsProfile && complete) _join();
                },
              ),
            ),
          ),
        ]),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('join_paste_v362'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _busy
                ? null
                : () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    final c = JoinCode.clean(data?.text ?? '');
                    if (c.isEmpty || !mounted) return;
                    _code.text = c;
                  },
            icon: const Icon(Icons.content_paste_rounded, size: 20),
            label: const Text('Paste code'),
          ),
        ),
        if (err != null && outcome != null) ...[
          const SizedBox(height: Space.s8),
          DsCard(
            key: const Key('join_error_v362'),
            warning: true,
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (JoinOutcomes.title(outcome).isNotEmpty) Text(JoinOutcomes.title(outcome), style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
              if (JoinOutcomes.title(outcome) != err) Text(err, style: AppText.label),
              if (JoinOutcomes.hint(outcome).isNotEmpty) Text(JoinOutcomes.hint(outcome), style: AppText.label),
            ]),
          ),
        ],
        const SizedBox(height: Space.s8),
        HtSafetyLine(InviteTexts.joinShares),
        const SizedBox(height: Space.s8),
        FilledButton(
          key: const Key('join_ride_v362'),
          onPressed: (_busy || needsProfile || !complete) ? null : _join,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          child: _busy
              ? SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTheme.primary))
              : Text(_serverBusy && err != null ? 'Try again' : 'Join ride'),
        ),
        const SizedBox(height: Space.s8),
        Align(
          child: TextButton.icon(
            key: const Key('join_checklist'),
            onPressed: () => PreRideChecklistScreen.open(context),
            icon: const Icon(Icons.checklist_rounded, size: 20),
            label: const Text('Pre-ride checklist'),
          ),
        ),
      ]),
    );
  }
}

/// Upper case letters and digits only, at most 6 (pasting a whole message keeps just the code characters).
class _JoinCodeFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final c = JoinCode.clean(newValue.text);
    return TextEditingValue(text: c, selection: TextSelection.collapsed(offset: c.length));
  }
}
