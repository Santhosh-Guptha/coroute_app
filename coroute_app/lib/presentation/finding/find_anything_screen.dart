import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../data/services/trip_storage_service.dart';
import '../../domain/finding/find_anything_index.dart';
import '../engagement/rate_and_feedback.dart';
import '../settings/features_guide_screen.dart';
import 'find_anything_catalog.dart';

/// Privacy-safe analytics & local MRU helper for Find anything.
/// Records ONLY that `'searchUsed'` occurred — never logs, stores or transmits query text.
class FindAnythingTracker {
  FindAnythingTracker._();

  static const String prefsRecentIdsKey = 'coroute_find_recent_ids_v1';
  static const String prefsSearchUsedCountKey = 'coroute_find_search_used_count_v1';

  /// Optional observer invoked strictly with `'searchUsed'` (never query text).
  static void Function(String eventName)? onEvent;

  static Future<List<String>> loadRecentIds() async {
    try {
      final sp = await SharedPreferences.getInstance();
      return sp.getStringList(prefsRecentIdsKey) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> recordTap(String itemId) async {
    try {
      final sp = await SharedPreferences.getInstance();
      final next = pushRecentFindId(sp.getStringList(prefsRecentIdsKey) ?? const [], itemId);
      await sp.setStringList(prefsRecentIdsKey, next);
    } catch (_) {}
  }

  static Future<void> recordSearchUsed() async {
    onEvent?.call(FindAnythingIndex.searchUsedAnalyticsEvent);
    try {
      final sp = await SharedPreferences.getInstance();
      final count = (sp.getInt(prefsSearchUsedCountKey) ?? 0) + 1;
      await sp.setInt(prefsSearchUsedCountKey, count);
    } catch (_) {}
  }
}

/// Full-screen Find anything search across settings, features, actions, local trips and crews.
class FindAnythingScreen extends StatefulWidget {
  final Future<void> Function(BuildContext context, FindEntry entry)? onOpenEntry;

  const FindAnythingScreen({super.key, this.onOpenEntry});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const FindAnythingScreen(), settings: const RouteSettings(name: '/find')));

  @override
  State<FindAnythingScreen> createState() => _FindAnythingScreenState();
}

class _FindAnythingScreenState extends State<FindAnythingScreen> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  List<String> _recentIds = const [];
  bool _recordedSearchUsed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRecent());
  }

  Future<void> _loadRecent() async {
    final ids = await FindAnythingTracker.loadRecentIds();
    if (mounted) setState(() => _recentIds = ids);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onQueryChanged(String val) {
    setState(() {});
    if (!_recordedSearchUsed && val.trim().isNotEmpty) {
      _recordedSearchUsed = true;
      unawaited(FindAnythingTracker.recordSearchUsed());
    }
  }

  Future<void> _open(FindEntry entry) async {
    // v3.62 QA (QA5 #13): the keyboard is closed before leaving, so it does not come back with the search on return
    // and one Back leaves Find anything (Back closed the keyboard first, then needed another tap or two).
    _focus.unfocus();
    await FindAnythingTracker.recordTap(entry.id);
    if (!mounted) return;
    setState(() => _recentIds = pushRecentFindId(_recentIds, entry.id));
    if (widget.onOpenEntry != null) {
      await widget.onOpenEntry!(context, entry);
      return;
    }
    await FindAnythingCatalog.openEntry(context, entry);
  }

  @override
  Widget build(BuildContext context) {
    final tripPlans = context.watch<TripPlansService?>();
    final tripStorage = context.watch<TripStorageService?>();
    final crews = context.watch<CrewsService?>();
    final flags = context.watch<FeatureFlagsService?>();

    final index = FindAnythingIndex(
      FindAnythingCatalog.build(
        tripPlans: tripPlans,
        tripStorage: tripStorage,
        crews: crews,
        flags: flags,
      ),
    );

    final query = _ctrl.text.trim();
    final results = query.isEmpty ? const <FindSearchResult>[] : index.search(query);
    final recents = query.isEmpty ? index.recentItems(_recentIds) : const <FindEntry>[];
    final popular = query.isEmpty ? index.popularItems() : const <FindEntry>[];

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          maxWidth: 720,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
                child: Row(
                  children: [
                    IconButton(
                      key: const Key('find_back'),
                      tooltip: 'Back',
                      // v3.62 QA: Back leaves at once, query or not (the clear button clears the query).
                      onPressed: () {
                        _focus.unfocus();
                        Navigator.of(context).maybePop();
                      },
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const SizedBox(width: Space.s4),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppTheme.card,
                          borderRadius: Radii.mdAll,
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: TextField(
                          key: const Key('find_anything_input'),
                          controller: _ctrl,
                          focusNode: _focus,
                          autofocus: true,
                          onChanged: _onQueryChanged,
                          style: AppText.body,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: 'Find settings, safety, trips, crews...',
                            hintStyle: AppText.body.copyWith(color: AppTheme.textFaint),
                            prefixIcon: Icon(Icons.search_rounded, color: AppTheme.accentText),
                            suffixIcon: _ctrl.text.isEmpty
                                ? null
                                : IconButton(
                                    key: const Key('find_anything_clear'),
                                    tooltip: 'Clear search',
                                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                    onPressed: () {
                                      _ctrl.clear();
                                      setState(() {});
                                    },
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: AppTheme.border),
              Expanded(
                child: query.isEmpty
                    ? ListView(
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, // v3.62 QA
                        padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.paddingOf(context).bottom + 24),
                        children: [
                          if (recents.isNotEmpty) ...[
                            const SectionTitle('Recent'),
                            const SizedBox(height: Space.s8),
                            for (final e in recents) _ResultTile(entry: e, onTap: () => _open(e)),
                            const SizedBox(height: Space.s16),
                          ],
                          const SectionTitle('Popular & safety'),
                          const SizedBox(height: Space.s8),
                          for (final e in popular) _ResultTile(entry: e, onTap: () => _open(e)),
                        ],
                      )
                    : results.isEmpty
                        ? _NoResults(query: query)
                        : ListView.builder(
                            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, // v3.62 QA
                            padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.paddingOf(context).bottom + 24),
                            itemCount: results.length,
                            itemBuilder: (_, i) => _ResultTile(
                              entry: results[i].entry,
                              onTap: () => _open(results[i].entry),
                            ),
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResultTile extends StatelessWidget {
  final FindEntry entry;
  final VoidCallback onTap;

  const _ResultTile({required this.entry, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s8),
      child: DsCard(
        key: ValueKey('find_result_${entry.id}'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        onTap: onTap,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: AppTheme.tint, borderRadius: Radii.smAll),
              alignment: Alignment.center,
              child: Icon(FindAnythingCatalog.iconFor(entry), color: AppTheme.accentText, size: 20),
            ),
            const SizedBox(width: Space.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(entry.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
                  const SizedBox(height: 4),
                  Text(
                    entry.breadcrumb,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.s8),
            Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
          ],
        ),
      ),
    );
  }
}

class _NoResults extends StatelessWidget {
  final String query;

  const _NoResults({required this.query});

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const Key('find_anything_empty'),
      padding: const EdgeInsets.fromLTRB(20, 36, 20, 24),
      children: [
        Icon(Icons.search_off_rounded, size: 48, color: AppTheme.muted),
        const SizedBox(height: Space.s12),
        Text(
          'Nothing for "$query"',
          textAlign: TextAlign.center,
          style: AppText.headline.copyWith(fontSize: 20),
        ),
        const SizedBox(height: Space.s8),
        Text(
          'Try simpler words like medical, offline, helmet, or open Features guide.',
          textAlign: TextAlign.center,
          style: AppText.body.copyWith(color: AppTheme.text2),
        ),
        const SizedBox(height: Space.s24),
        DsButton(
          key: const Key('find_empty_features_guide'),
          label: 'Features guide',
          icon: Icons.auto_awesome_outlined,
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const FeaturesGuideScreen())),
        ),
        const SizedBox(height: Space.s12),
        OutlinedButton.icon(
          key: const Key('find_empty_feedback'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => RateAndFeedback.openFeedback(
            context,
            category: FeedbackCategory.other,
            initialMessage: 'Could not find: "$query"',
          ),
          icon: const Icon(Icons.feedback_outlined),
          label: const Text('Send feedback'),
        ),
      ],
    );
  }
}
