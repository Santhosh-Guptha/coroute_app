import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/trip_history_model.dart';
import '../../data/services/api_client.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../report/trip_report_screen.dart';
import 'admin_convoy_inspector.dart';
import 'admin_diag_logs_screen.dart';
import 'admin_rider_insights.dart';
import 'admin_ui.dart';
import '../score/admin_rider_score_section.dart';

/// Master admin: one user. Profile, account status with hold, block and
/// delete, and every ride they joined. A ride opens a short sheet with its
/// members and a button to the report (or the live ride).
class AdminUserDetailsScreen extends StatefulWidget {
  final String userId;
  final Map<String, dynamic>? initialUser;

  /// True when shown beside the users list on a wide screen (no back button).
  final bool embedded;

  /// Called after the account status changed (the list reloads).
  final VoidCallback? onChanged;

  /// Called after the account was deleted. When null the screen closes itself.
  final VoidCallback? onDeleted;

  const AdminUserDetailsScreen({
    super.key,
    required this.userId,
    this.initialUser,
    this.embedded = false,
    this.onChanged,
    this.onDeleted,
  });

  @override
  State<AdminUserDetailsScreen> createState() => _AdminUserDetailsScreenState();
}

class _AdminUserDetailsScreenState extends State<AdminUserDetailsScreen> {
  Map<String, dynamic>? _user;
  Map<String, dynamic>? _activeGroup;
  List<Map<String, dynamic>> _groups = [];
  Map<String, dynamic>? _riderScore; // 3.55 rider score breakdown
  bool _loading = true;
  bool _loaded = false;
  String? _error;
  bool _isActionInProgress = false;

  /// Bumped on every reload so the riding numbers below reload with the profile.
  int _reloadTick = 0;

  @override
  void initState() {
    super.initState();
    _user = widget.initialUser;
    _loadDetails();
  }

  Future<void> _loadDetails() async {
    setState(() {
      _loading = true;
      _error = null;
      _reloadTick++;
    });
    String? error;
    try {
      final res = await context.read<ApiClient>().get('/admin/users/${widget.userId}/details');
      if (res is Map) {
        final m = Map<String, dynamic>.from(res);
        _user = m['user'] is Map ? Map<String, dynamic>.from(m['user']) : _user;
        _activeGroup = m['activeGroup'] is Map ? Map<String, dynamic>.from(m['activeGroup']) : null;
        _groups = adminMapList(m['groups']);
        _riderScore = m['riderScore'] is Map ? Map<String, dynamic>.from(m['riderScore']) : null;
      }
      _loaded = true;
    } on ApiException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Could not load user details.';
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = error;
    });
    if (error != null && _user != null) adminSnack(context, error, error: true);
  }

  /// 3.55 moderation: removes the rider's profile picture (DELETE /admin/users/:userId/avatar).
  Future<void> _removeAvatar() async {
    final ok = await confirmAction(context,
        title: 'Remove profile picture?', message: 'The rider can upload a new one later.', confirmLabel: 'Remove', destructive: true);
    if (!ok || !mounted) return;
    try {
      await context.read<ApiClient>().delete('/admin/users/${Uri.encodeComponent(widget.userId)}/avatar');
      if (!mounted) return;
      adminSnack(context, 'Profile picture removed');
      await _loadDetails();
    } on ApiException catch (e) {
      if (mounted) adminSnack(context, e.message, error: true);
    }
  }

  /// 3.55 diagnostics: asks the rider's app for its log (socket / push; the rider must tap Send).
  Future<void> _askForLogs() async {
    final ok = await confirmAction(context,
        title: 'Ask for app logs?',
        message: '$_name gets a request in the app. Nothing is sent unless they tap Send. This is recorded in the audit log.',
        confirmLabel: 'Ask');
    if (!ok || !mounted) return;
    try {
      final res = await context.read<ApiClient>().post('/admin/diag-logs/request', {'userId': widget.userId});
      if (!mounted) return;
      final delivered = res is Map && (res['delivered'] == true);
      adminSnack(context, delivered ? 'Request sent to the app' : 'Request saved: shown when they next open the app');
    } on ApiException catch (e) {
      if (mounted) adminSnack(context, e.message, error: true);
    }
  }

  bool get _isInActiveConvoy => _activeGroup != null;

  String get _name {
    final n = (_user?['name']?.toString() ?? '').trim();
    return n.isEmpty ? 'This user' : n;
  }

  Future<void> _updateStatus(String status) async {
    if (_isInActiveConvoy && status != 'ACTIVE') {
      adminSnack(context, 'Cannot hold or block a user who is in a live ride.', error: true);
      return;
    }

    String reason = '';
    if (status != 'ACTIVE') {
      final hold = status == 'ON_HOLD';
      final typed = await showAppSheet<String>(
        context,
        isScrollControlled: true,
        title: hold ? 'Put account on hold?' : 'Block account?',
        builder: (_) => _ReasonSheet(
          message: hold
              ? '$_name is signed out and cannot sign in until you release the hold.'
              : '$_name is signed out and cannot use CoRoute until you unblock the account.',
          confirmLabel: hold ? 'Put on hold' : 'Block account',
          destructive: !hold,
        ),
      );
      if (typed == null) return;
      reason = typed;
    }

    if (!mounted) return;
    setState(() => _isActionInProgress = true);
    try {
      final res = await context.read<ApiClient>().patch('/admin/users/${widget.userId}/status', {
        'status': status,
        'reason': reason,
      });
      if (res is Map && res['user'] is Map) {
        _user = Map<String, dynamic>.from(res['user']);
      }
      if (mounted) {
        adminSnack(context, status == 'ACTIVE' ? 'Account active again.' : (status == 'ON_HOLD' ? 'Account on hold.' : 'Account blocked.'));
      }
      widget.onChanged?.call();
    } on ApiException catch (e) {
      if (mounted) adminSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _isActionInProgress = false);
    }
  }

  Future<void> _deleteUser() async {
    final confirm = await confirmAction(
      context,
      title: 'Delete this account?',
      message: 'Permanently delete ${_user?['name'] ?? 'this user'}? Their account, profile and personal records are removed. This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirm || !mounted) return;

    setState(() => _isActionInProgress = true);
    try {
      await context.read<ApiClient>().delete('/admin/users/${widget.userId}');
      if (mounted) {
        adminSnack(context, 'Account deleted.');
        final onDeleted = widget.onDeleted;
        if (onDeleted != null) {
          onDeleted();
        } else {
          Navigator.pop(context, true);
        }
      }
    } on ApiException catch (e) {
      if (mounted) adminSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _isActionInProgress = false);
    }
  }

  static bool _groupIsLive(Map<String, dynamic> g) =>
      g['tripStatus'] == 'STARTED' || g['tripStatus'] == 'PLANNING' || g['tripStatus'] == 'PAUSED';

  void _openGroupReport(Map<String, dynamic> g) {
    final groupId = g['groupId']?.toString() ?? '';
    if (_groupIsLive(g)) {
      final convoyService = context.read<ConvoyService>();
      final room = convoyService.allConvoys[groupId];
      if (room != null) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => AdminConvoyInspector(convoy: room)));
        return;
      }
    }

    final trip = TripHistoryModel(
      tripId: g['tripId']?.toString() ?? '',
      tripName: g['name']?.toString() ?? 'Ride',
      startLocationName: g['startName']?.toString() ?? '',
      destinationName: g['destinationName']?.toString() ?? '',
      startTimeEpochMs: (g['startedAt'] as num?)?.toInt() ?? 0,
      endTimeEpochMs: (g['endedAt'] as num?)?.toInt() ?? 0,
      totalDistanceKm: (g['totalDistanceKm'] as num?)?.toDouble() ?? 0.0,
      topSpeedKmh: 0,
      avgSpeedKmh: 0,
      riderCount: (g['members'] as List?)?.length ?? 1,
      groupId: groupId,
      source: 'server',
    );
    Navigator.push(context, MaterialPageRoute(builder: (_) => TripReportScreen(trip: trip, adminView: true)));
  }

  void _showGroup(Map<String, dynamic> g) {
    final members = adminMapList(g['members']);
    final live = _groupIsLive(g);
    final from = g['startName']?.toString() ?? '';
    final to = g['destinationName']?.toString() ?? '';
    final route = (from.isNotEmpty || to.isNotEmpty) ? '${from.isEmpty ? 'Start' : from} to ${to.isEmpty ? 'Destination' : to}' : null;
    showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSheetHeader(title: g['name']?.toString() ?? 'Ride', subtitle: route),
          DsSectionHeader('Riders (${members.length})'),
          const SizedBox(height: 8),
          Flexible(
            child: members.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('No member list was kept for this ride.', style: AppText.body.copyWith(color: AppTheme.text2)),
                  )
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final m in members)
                        Container(
                          constraints: const BoxConstraints(minHeight: 56),
                          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppTheme.border))),
                          child: Row(
                            children: [
                              RiderAvatar(name: m['name']?.toString() ?? 'Rider', size: 36),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${m['name'] ?? 'Rider'}${m['userId'] == widget.userId ? ' (this user)' : ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppText.body.copyWith(fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      [adminRoleLabel(m['role']), if ((m['vehicleType'] ?? '').toString().isNotEmpty) m['vehicleType'].toString()].join(', '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppText.caption,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          DsButton(
            label: live ? 'Open live ride' : 'Open trip report',
            icon: live ? Icons.map_rounded : Icons.description_rounded,
            onPressed: () {
              Navigator.pop(ctx);
              _openGroupReport(g);
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = _user ?? const <String, dynamic>{};
    final title = (u['name']?.toString() ?? '').trim();
    final Widget content;
    if (_user == null && _error != null) {
      content = AdminScrollFill(child: AdminErrorState(message: _error!, onRetry: _loadDetails));
    } else {
      final isMasterAdmin = u['role'] == AppConstants.adminRole;
      final status = AccountStatus.fromCode(u['status'] ?? 'ACTIVE');
      content = ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(20, widget.embedded ? 12 : 4, 20, 28),
        children: [
          _header(u, status, isMasterAdmin),
          if (_isInActiveConvoy) ...[
            const SizedBox(height: 12),
            _activeRide(),
          ],
          const AdminSectionLabel('Profile'),
          _profile(u),
          // Riding numbers, plan and access, payments, devices (and the edits of plan, trip limit and role).
          AdminRiderInsights(
            key: ValueKey('insights-${widget.userId}-$_reloadTick'),
            userId: widget.userId,
            isSelf: context.watch<AuthService>().currentUserId == widget.userId,
            onChanged: widget.onChanged,
          ),
          const AdminSectionLabel('Rider score'),
          AdminRiderScoreSection(data: _riderScore),
          if (!isMasterAdmin) ...[
            const AdminSectionLabel('Account'),
            _actions(status),
          ],
          AdminSectionLabel('Rides (${_groups.length})'),
          AdminTable(
            empty: Text(
              _loaded ? 'No rides yet.' : (_error != null ? 'Rides could not be loaded. Pull down to try again.' : 'Loading rides...'),
              style: AppText.body.copyWith(color: AppTheme.text2),
            ),
            rows: [for (var i = 0; i < _groups.length; i++) _groupRow(_groups[i], last: i == _groups.length - 1)],
          ),
        ],
      );
    }

    return AdminShell(
      primary: !widget.embedded,
      title: title.isEmpty ? 'User' : title,
      subtitle: widget.embedded ? null : 'Account and rides',
      onBack: widget.embedded ? null : () => Navigator.maybePop(context),
      actions: [AdminIconAction(icon: Icons.refresh_rounded, label: 'Refresh', onTap: _loadDetails)],
      body: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.embedded ? adminMaxContentWidth : 800),
          child: LoadingState(
            loading: _loading,
            hasData: _user != null || _error != null,
            child: adminRefresh(onRefresh: _loadDetails, child: content),
          ),
        ),
      ),
    );
  }

  Widget _header(Map<String, dynamic> u, AccountStatus status, bool isMasterAdmin) {
    final name = (u['name']?.toString() ?? '').trim();
    final email = u['email']?.toString() ?? '';
    return DsCard(
      child: Row(
        children: [
          RiderAvatar(name: name.isEmpty ? '?' : name, size: 56, color: isMasterAdmin ? AppTheme.warnText : null),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name.isEmpty ? 'Rider' : name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title),
                // 3.55 public username; the profile picture can be removed here (moderation).
                if ((u['username']?.toString() ?? '').isNotEmpty)
                  Text('@${u['username']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label),
                if (email.isNotEmpty) Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label),
                if (u['avatarUrl'] is String)
                  TextButton.icon(
                    onPressed: () => _removeAvatar(),
                    icon: const Icon(Icons.hide_image_rounded, size: 18),
                    label: const Text('Remove profile picture'),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    StatusTextChip.account(status),
                    if (isMasterAdmin) StatusTextChip(icon: Icons.admin_panel_settings_rounded, text: 'Admin', color: AppTheme.warnText),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _activeRide() {
    final gName = _activeGroup?['name']?.toString() ?? 'a live ride';
    final role = adminRoleLabel(_activeGroup?['role']);
    return RideAlert(
      tier: AlertTier.normal,
      title: 'In a live ride: $gName',
      message: 'Role: $role. Hold and block are not available until the ride ends.',
    );
  }

  Widget _profile(Map<String, dynamic> u) {
    final created = (u['createdAt'] as num?)?.toInt() ?? 0;
    final lastActive = (u['lastActiveAt'] as num?)?.toInt() ?? 0;
    final fmt = DateFormat('d MMM yyyy, HH:mm');
    final phone = u['phone']?.toString() ?? '';
    final vehicleNo = u['vehicleNo']?.toString() ?? '';
    final reason = (u['statusReason'] ?? '').toString();
    final rows = <(String, String)>[
      ('Phone', phone.isNotEmpty ? phone : 'Not provided'),
      ('Vehicle', '${u['vehicleType'] ?? 'Motorcycle'}${vehicleNo.isNotEmpty ? ', $vehicleNo' : ''}'),
      if ((u['emergencyContact'] ?? '').toString().isNotEmpty)
        ('Emergency contact', '${u['emergencyContactName'] ?? 'ICE'}, ${u['emergencyContact']}'),
      if (created > 0) ('Registered', fmt.format(DateTime.fromMillisecondsSinceEpoch(created))),
      if (lastActive > 0) ('Last active', fmt.format(DateTime.fromMillisecondsSinceEpoch(lastActive))),
      if (reason.isNotEmpty) ('Status reason', reason),
    ];
    return DsCard(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++)
            Container(
              constraints: const BoxConstraints(minHeight: 52),
              decoration: BoxDecoration(border: i < rows.length - 1 ? Border(bottom: BorderSide(color: AppTheme.border)) : null),
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(rows[i].$1, style: AppText.caption.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  SelectableText(rows[i].$2, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _actions(AccountStatus status) {
    final isHeld = status == AccountStatus.onHold;
    final isBlocked = status == AccountStatus.blocked;
    final locked = _isActionInProgress || _isInActiveConvoy;

    return DsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_isInActiveConvoy)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: StatusLine(
                icon: Icons.info_rounded,
                text: 'Status cannot change while they are in a live ride.',
                color: AppTheme.warnText,
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (isHeld)
                _ActionButton(
                  icon: Icons.play_circle_rounded,
                  label: 'Release hold',
                  tone: _ActionTone.brand,
                  onTap: locked ? null : () => _updateStatus('ACTIVE'),
                )
              else
                _ActionButton(
                  icon: Icons.pause_circle_rounded,
                  label: 'Put on hold',
                  tone: _ActionTone.warn,
                  onTap: locked ? null : () => _updateStatus('ON_HOLD'),
                ),
              if (isBlocked)
                _ActionButton(
                  icon: Icons.check_circle_rounded,
                  label: 'Unblock',
                  tone: _ActionTone.brand,
                  onTap: locked ? null : () => _updateStatus('ACTIVE'),
                )
              else
                _ActionButton(
                  icon: Icons.block_rounded,
                  label: 'Block',
                  tone: _ActionTone.danger,
                  onTap: locked ? null : () => _updateStatus('BLOCKED'),
                ),
              // 3.55 diagnostics log: ask the rider's app for its log / see the logs they sent.
              _ActionButton(
                icon: Icons.bug_report_outlined,
                label: 'Ask for logs',
                tone: _ActionTone.warn,
                onTap: _isActionInProgress ? null : _askForLogs,
              ),
              _ActionButton(
                icon: Icons.list_alt_rounded,
                label: 'App logs',
                tone: _ActionTone.warn,
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AdminDiagLogsScreen(userId: widget.userId, title: '$_name: app logs'))),
              ),
              _ActionButton(
                icon: Icons.delete_forever_rounded,
                label: 'Delete account',
                tone: _ActionTone.danger,
                onTap: _isActionInProgress ? null : _deleteUser,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _groupRow(Map<String, dynamic> g, {bool last = false}) {
    final started = (g['startedAt'] as num?)?.toInt() ?? 0;
    final dateStr = started > 0 ? DateFormat('EEE d MMM yyyy, HH:mm').format(DateTime.fromMillisecondsSinceEpoch(started)) : 'Date unknown';
    final distanceKm = (g['totalDistanceKm'] as num?)?.toDouble() ?? 0.0;
    final movingMs = (g['movingMs'] as num?)?.toInt() ?? 0;
    final members = (g['members'] as List?)?.length ?? 0;
    final live = _groupIsLive(g);
    final facts = [
      formatDistance(distanceKm * 1000),
      '${formatDuration(Duration(milliseconds: movingMs))} riding',
      '$members ${members == 1 ? 'rider' : 'riders'}',
    ].join(', ');
    return AdminRow(
      leading: AdminRowIcon(live ? Icons.two_wheeler_rounded : Icons.route_rounded, color: live ? AppTheme.accentText : AppTheme.muted),
      title: g['name']?.toString() ?? 'Ride',
      subtitle: '$dateStr, ${adminRoleLabel(g['userRole'])}',
      detail: facts,
      status: live ? StatusTextChip(icon: Icons.sensors_rounded, text: 'Live now', color: AppTheme.accentText) : null,
      divider: !last,
      onTap: () => _showGroup(g),
    );
  }
}

enum _ActionTone { brand, warn, danger }

/// 48 px account action: solid teal for the positive action, outlined amber
/// or red for hold, block and delete. Greyed out while locked.
class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final _ActionTone tone;
  final VoidCallback? onTap;

  const _ActionButton({required this.icon, required this.label, required this.tone, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final Color fg;
    final Color bg;
    final Color border;
    switch (tone) {
      case _ActionTone.brand:
        fg = Colors.white;
        bg = AppTheme.brand;
        border = AppTheme.brand;
      case _ActionTone.warn:
        fg = AppTheme.warnText;
        bg = AppTheme.card;
        border = AppTheme.warnBorder;
      case _ActionTone.danger:
        fg = AppTheme.sos;
        bg = AppTheme.card;
        border = AppTheme.sos;
    }
    return AnimatedOpacity(
      duration: AppMotion.fast,
      opacity: enabled ? 1 : 0.45,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: border, width: 2)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: fg),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 14, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Form for hold and block: what happens, an optional reason, one button.
/// Pops with the reason ('' when empty); dismissing pops null.
class _ReasonSheet extends StatefulWidget {
  final String message;
  final String confirmLabel;
  final bool destructive;

  const _ReasonSheet({required this.message, required this.confirmLabel, required this.destructive});

  @override
  State<_ReasonSheet> createState() => _ReasonSheetState();
}

class _ReasonSheetState extends State<_ReasonSheet> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final side = BorderSide(color: AppTheme.border);
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.message, style: AppText.body.copyWith(color: AppTheme.text2)),
          const SizedBox(height: 16),
          TextField(
            controller: _ctrl,
            maxLines: 2,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            style: AppText.body,
            decoration: InputDecoration(
              labelText: 'Reason (optional)',
              filled: true,
              fillColor: AppTheme.card,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: side),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: side),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: AppTheme.accentText, width: 1.5)),
            ),
          ),
          const SizedBox(height: 16),
          DsButton(
            label: widget.confirmLabel,
            tone: widget.destructive ? DsButtonTone.sos : DsButtonTone.warn,
            onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          ),
          const SizedBox(height: 8),
          DsButton(
            label: 'Cancel',
            tone: DsButtonTone.outline,
            height: 48,
            fontSize: 15,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}
