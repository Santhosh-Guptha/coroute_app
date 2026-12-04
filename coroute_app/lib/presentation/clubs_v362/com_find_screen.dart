import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/club_join_rules_service.dart';
import '../../data/services/communities_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/social/club_fields.dart';
import '../../domain/social/community_hub.dart';
import '../road_cred/road_cred_widgets.dart';
import '../social/crew_create_flow.dart';
import '../social/crew_detail_screen.dart';
import '../widgets/feature_switch.dart';
import 'club_page_screen.dart';
import 'club_widgets_v362.dart';

/// v3.62 wave 2 Com_Find ("Find your tribe"), behind `redesignV362`: search by name (GET /communities/discover?q=),
/// filters on what the gateway sends (how to get in, pack size), and Join / Ask to join / Cancel request in the row.
/// With `clubJoinRules` on, Join opens the club page so the conditions are checked first. v3.62 round 2: a city chip
/// and sort chips (most riders, most active, friends in it, newest) sent to the gateway, and rows in the club's look
/// with friends in it and rides in the last 30 days when the gateway sends them. "Closest" is not offered.
class ComFindScreen extends StatefulWidget {
  const ComFindScreen({super.key, this.initialQuery = ''});
  final String initialQuery;

  static Future<void> open(BuildContext context, {String query = ''}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ComFindScreen(initialQuery: query)));

  @override
  State<ComFindScreen> createState() => _ComFindScreenState();
}

class _ComFindScreenState extends State<ComFindScreen> {
  late final TextEditingController _q = TextEditingController(text: widget.initialQuery);
  List<CommunitySummary>? _all;
  String? _error;
  CommunityFilter _filter = CommunityFilter.none;
  String _city = '';
  DiscoverSort _sort = DiscoverSort.members;
  Timer? _debounce;
  final Set<String> _busy = {};

  /// v3.62 audit: each search gets a number; an answer to an older one is dropped, so it never overwrites newer results.
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final my = ++_seq;
    final api = context.read<ApiClient?>();
    if (api == null) {
      // v3.62 audit: no API client (signed out / offline start): say so instead of a spinner that never stops.
      setState(() => _error = 'You are offline. Connect and try again.');
      return;
    }
    try {
      final list = await CommunitiesService(api).discover(q: _q.text, city: _city, sort: _sort);
      if (mounted && my == _seq) {
        setState(() {
          _all = list;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      // v3.62: BAD_SORT / BAD_CITY / FEATURE_OFF as plain words.
      final msg = ClubFieldError.from(status: e.statusCode, code: e.code, reason: e.reason, body: e.body, fallback: e.message).message;
      if (mounted && my == _seq) setState(() => _error = msg);
    } catch (_) {
      if (mounted && my == _seq) setState(() => _error = 'Could not load communities.');
    }
  }

  /// v3.62 round 2: the city to look in (free text, as clubs set it).
  Future<void> _pickCity() async {
    final next = await showDialog<String>(context: context, builder: (_) => _CityDialog(initial: _city));
    if (next == null || !mounted || next == _city) return;
    setState(() => _city = next);
    await _load();
  }

  void _setSort(DiscoverSort s) {
    if (s == _sort) return;
    setState(() => _sort = s);
    _load();
  }

  List<CommunitySummary> get _shown => [for (final c in _all ?? const <CommunitySummary>[]) if (_filter.matches(isPublic: c.isPublic, memberCount: c.memberCount)) c];

  Future<void> _filters() async {
    final next = await showAppSheet<CommunityFilter>(
      context,
      title: 'Filters',
      isScrollControlled: true,
      builder: (_) => _FilterSheet(initial: _filter, countFor: (f) => [for (final c in _all ?? const <CommunitySummary>[]) if (f.matches(isPublic: c.isPublic, memberCount: c.memberCount)) c].length),
    );
    if (next != null && mounted) setState(() => _filter = next);
  }

  Future<void> _join(CommunitySummary c) async {
    // v3.62 round 2: read, not watched (this runs from a tap, outside build).
    if ((context.featureOnNow(FeatureFlagsService.clubJoinRulesFlag) && context.read<ClubJoinRulesService?>() != null) || c.club) {
      await ClubPageScreen.open(context, c.crewId);
    } else {
      setState(() => _busy.add(c.crewId));
      await joinClub(context, c.crewId);
      if (mounted) setState(() => _busy.remove(c.crewId));
    }
    await _load();
  }

  Future<void> _cancel(CommunitySummary c) async {
    final api = context.read<ApiClient?>();
    if (api == null) return;
    final err = await CommunitiesService(api).cancelRequest(c.crewId);
    if (!mounted) return;
    if (err != null) showAppToast(context, err, error: true);
    await _load();
  }

  Future<void> _startCrew() async {
    final id = await CreateCrewFlow.open(context);
    if (id != null && mounted) await CrewDetailScreen.open(context, id);
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    return RcPage(
      title: rcT('v362.com.find.title'),
      subtitle: rcT('v362.com.find.sub'),
      onRefresh: _load,
      children: [
        TextField(
          key: const Key('com_find_search'),
          controller: _q,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: rcT('v362.com.find.search')),
          onChanged: (_) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 350), _load);
          },
          onSubmitted: (_) => _load(),
        ),
        const SizedBox(height: Space.s8),
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          ActionChip(
            key: const Key('com_find_filters'),
            avatar: const Icon(Icons.tune_rounded, size: 18),
            label: Text(_filter.count == 0 ? 'Filters' : 'Filters · ${_filter.count}'),
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onPressed: _filters,
          ),
          if (_filter.access != CommunityAccess.any)
            InputChip(label: Text(_filter.access.label), materialTapTargetSize: MaterialTapTargetSize.padded, onDeleted: () => setState(() => _filter = _filter.copyWith(access: CommunityAccess.any))),
          if (_filter.size != PackSize.any)
            InputChip(label: Text(_filter.size.label), materialTapTargetSize: MaterialTapTargetSize.padded, onDeleted: () => setState(() => _filter = _filter.copyWith(size: PackSize.any))),
          if (clubsV362On(context))
            _city.isEmpty
                ? ActionChip(
                    key: const Key('com_find_city'),
                    avatar: const Icon(Icons.location_city_rounded, size: 18),
                    label: Text(rcT('v362.com.find.cityAny')),
                    tooltip: rcT('v362.com.find.city'),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onPressed: _pickCity,
                  )
                : InputChip(
                    key: const Key('com_find_city'),
                    avatar: const Icon(Icons.location_city_rounded, size: 18),
                    label: Text(_city),
                    tooltip: rcT('v362.com.find.city'),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onPressed: _pickCity,
                    onDeleted: () {
                      setState(() => _city = '');
                      _load();
                    },
                  ),
        ]),
        if (clubsV362On(context)) ...[
          const SizedBox(height: 4),
          Semantics(
            label: rcT('v362.com.find.sort'),
            container: true,
            child: Wrap(key: const Key('com_find_sort'), spacing: 8, runSpacing: 4, children: [
              for (final s in DiscoverSort.values)
                ChoiceChip(
                  key: Key('com_find_sort_${s.wire}'),
                  label: Text(s.label),
                  selected: _sort == s,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: (_) => _setSort(s),
                ),
            ]),
          ),
        ],
        const SizedBox(height: Space.s8),
        if (_all == null && _error == null)
          const RcLoading()
        else if (_error != null && _all == null)
          RcError(onRetry: _load, title: _error)
        else ...[
          Text('${shown.length} ${shown.length == 1 ? 'community' : 'communities'}', key: const Key('com_find_count'), style: AppText.label),
          const SizedBox(height: Space.s8),
          for (final c in shown) _row(c),
          if (shown.isEmpty)
            DsCard(
              key: const Key('com_find_empty'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(rcT('v362.com.find.empty.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                Text(rcT('v362.com.find.empty.sub'), style: AppText.caption),
                const SizedBox(height: 8),
                DsButton(key: const Key('com_find_start'), label: rcT('v362.com.hub.start'), icon: Icons.add_rounded, tone: DsButtonTone.outline, onPressed: _startCrew),
              ]),
            ),
        ],
      ],
    );
  }

  Widget _row(CommunitySummary c) {
    final meta = '${fmtThousands(c.memberCount)} ${c.memberCount == 1 ? 'rider' : 'riders'} · ${c.isPublic ? 'Public' : 'Private'}${c.club ? ' · Club' : ''}';
    // v3.62 round 2: shown only when the gateway sends them (never as 0 for a field it left out).
    final extra = [
      if (c.city != null) c.city!,
      if (c.friendsHere case final f? when f > 0) '$f ${f == 1 ? 'friend' : 'friends'} in it',
      if (c.ridesLast30Days case final r?) '$r ${r == 1 ? 'ride' : 'rides'} in 30 days',
    ].join(' · ');
    final line = switch (c.status) {
      'REQUESTED' => 'Request sent. An admin will let you in.',
      'MEMBER' => 'You ride with this pack',
      _ => c.isPublic ? (c.description.isNotEmpty ? c.description : 'Open to all') : 'Riders ask to join, admins approve',
    };
    final Widget action = switch (c.status) {
      'MEMBER' => TextButton(style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => CrewDetailScreen.open(context, c.crewId), child: const Text('Open')),
      'REQUESTED' => TextButton(key: Key('com_find_cancel_${c.crewId}'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => _cancel(c), child: const Text('Cancel request')),
      _ => c.club
          ? TextButton(style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => ClubPageScreen.open(context, c.crewId), child: const Text('Open'))
          : TextButton(
              key: Key('com_find_join_${c.crewId}'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _busy.contains(c.crewId) ? null : () => _join(c),
              child: Text(c.isPublic ? 'Join' : 'Ask to join'),
            ),
    };
    return Padding(
      key: Key('com_find_row_${c.crewId}'),
      padding: const EdgeInsets.only(bottom: Space.s8),
      child: DsCard(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
              onTap: () => c.status == 'MEMBER' ? CrewDetailScreen.open(context, c.crewId) : ClubPageScreen.open(context, c.crewId),
              child: Row(children: [
                ClubStamp(name: c.name, photoUrl: c.photoUrl, size: 52, tilt: 0, look: c.look),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                    Text(meta, style: AppText.caption),
                    if (extra.isNotEmpty) Text(extra, key: Key('com_find_extra_${c.crewId}'), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.accentText)),
                    Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
                  ]),
                ),
              ]),
          ),
          Align(alignment: Alignment.centerRight, child: action),
        ]),
      ),
    );
  }
}

/// v3.62 round 2: the city to look in (owns its text field, so it lives as long as the dialog does).
class _CityDialog extends StatefulWidget {
  const _CityDialog({required this.initial});
  final String initial;
  @override
  State<_CityDialog> createState() => _CityDialogState();
}

class _CityDialogState extends State<_CityDialog> {
  late final TextEditingController _ctl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(rcT('v362.com.find.city')),
        content: TextField(
          key: const Key('com_find_city_field'),
          controller: _ctl,
          autofocus: true,
          maxLength: 60,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(hintText: rcT('v362.com.find.cityAny')),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(key: const Key('com_find_city_ok'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => Navigator.pop(context, _ctl.text.trim()), child: const Text('Show clubs')),
        ],
      );
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial, required this.countFor});
  final CommunityFilter initial;
  final int Function(CommunityFilter f) countFor;
  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late CommunityFilter _f = widget.initial;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(key: const Key('com_filter_clear'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => setState(() => _f = CommunityFilter.none), child: const Text('Clear all')),
          ),
          Text('How to get in', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          RcFilter<CommunityAccess>(values: CommunityAccess.values, selected: _f.access, label: (a) => a.label, onChanged: (a) => setState(() => _f = _f.copyWith(access: a))),
          const SizedBox(height: Space.s12),
          Text('Pack size', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          RcFilter<PackSize>(values: PackSize.values, selected: _f.size, label: (s) => s.label, onChanged: (s) => setState(() => _f = _f.copyWith(size: s))),
          const SizedBox(height: Space.s16),
          DsButton(key: const Key('com_filter_show'), label: 'Show ${widget.countFor(_f)} communities', onPressed: () => Navigator.pop(context, _f)),
        ],
      );
}
