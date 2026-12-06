// Pure-Dart search engine, synonym table, recent/popular lists, and privacy-safe usage tracker for U2 Find anything.

enum FindSourceKind { feature, setting, action, trip, crew }

/// Destination descriptor resolved by UI navigation handlers.
class FindTargetRoute {
  final String screenId;
  final String? highlightKey;
  final String? itemId;

  const FindTargetRoute(this.screenId, {this.highlightKey, this.itemId});
}

/// One searchable entry in Find anything or Settings search.
class FindEntry {
  final String id;
  final String title;
  final String subtitle;
  final String breadcrumb;
  final FindSourceKind source;
  final FindTargetRoute target;
  final List<String> keywords;
  final String? featureFlag;

  const FindEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.breadcrumb,
    required this.source,
    required this.target,
    this.keywords = const [],
    this.featureFlag,
  });
}

/// Scored search hit returned by [FindAnythingIndex.search].
class FindSearchResult {
  final FindEntry entry;
  final int score;
  final String matchReason;

  const FindSearchResult({
    required this.entry,
    required this.score,
    required this.matchReason,
  });
}

/// Common rider terms mapped to canonical search concepts so plain language finds exact features/settings.
class FindSynonymTable {
  FindSynonymTable._();

  static const Map<String, List<String>> _groups = {
    'medical': ['blood', 'allergy', 'allergies', 'donor', 'medical id', 'health', 'emergency card'],
    'guardian': ['family', 'parents', 'mom', 'dad', 'wife', 'husband', 'partner', 'track me', 'live link', 'guardian'],
    'voice': ['intercom', 'walkie', 'walkie talkie', 'mic', 'microphone', 'talk', 'ptt', 'radio', 'voice', 'speak', 'spoken'],
    'offline': ['offline', 'no signal', 'no network', 'dead zone', 'no data', 'mesh', 'ble', 'corridor', 'map pack', 'tiles'],
    'fuel': ['fuel', 'petrol', 'gas', 'range', 'tank', 'mileage', 'reserve', 'refuel'],
    'crash_sos': ['crash', 'fall', 'accident', 'impact', 'sos', 'emergency', '112', 'rescue', 'help'],
    'helmet_audio': ['helmet', 'earbuds', 'headset', 'bluetooth', 'sena', 'cardo', 'remote', 'volume button', 'wind'],
    'gpx': ['gpx', 'kml', 'import', 'export', 'track', 'replay', 'relive'],
    // v3.62 QA: Text size lives on the Appearance & language page.
    'appearance': ['dark mode', 'light mode', 'theme', 'palette', 'appearance', 'night mode', 'text size', 'font size', 'bigger text', 'smaller text'],
    'language': ['hindi', 'telugu', 'language', 'translate', 'english'],
    'garage': ['bike', 'motorcycle', 'service', 'odometer', 'tyre', 'chain', 'oil', 'garage'],
    'expenses': ['bill', 'split', 'expense', 'money', 'cost', 'fuel split'],
    'weather': ['weather', 'rain', 'storm', 'thunderstorm', 'wind', 'forecast'],
    'account_privacy': ['password', 'email', 'delete account', 'sign out', 'privacy', 'terms', 'app lock', 'pin'],
    'score': ['leaderboard', 'score', 'rank', 'points', 'safety score'],
    'trips': ['plan', 'trip', 'convoy', 'schedule', 'join ride', 'start ride', 'invite', 'code'],
    'siren': ['siren', 'ambulance', 'police', 'fire truck'],
    'battery': ['battery', 'power', 'drain', 'background', 'sleep', 'kill'],
    'checklist': ['checklist', 'prep', 'ready', 'checks', 'documents'],
  };

  /// Returns all concept keys + sibling terms associated with a normalized query token or phrase.
  static Set<String> expandTerms(String normalizedQuery) {
    final terms = <String>{};
    if (normalizedQuery.isEmpty) return terms;
    final words = normalizedQuery.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    for (final entry in _groups.entries) {
      var matched = entry.key.contains(normalizedQuery) || normalizedQuery.contains(entry.key);
      if (!matched) {
        for (final phrase in entry.value) {
          if (phrase == normalizedQuery ||
              phrase.startsWith(normalizedQuery) ||
              normalizedQuery.contains(phrase) ||
              (words.length == 1 && words.first.length >= 2 && phrase.split(' ').any((pw) => pw.startsWith(words.first)))) {
            matched = true;
            break;
          }
        }
      }
      if (matched) {
        terms.add(entry.key);
        terms.addAll(entry.value);
      }
    }
    return terms;
  }
}

class _IndexedEntry {
  final FindEntry entry;
  final String titleLower;
  final List<String> titleWords;
  final String subtitleLower;
  final String breadcrumbLower;
  final List<String> keywordsLower;
  final Set<String> conceptsLower;

  _IndexedEntry(
    this.entry,
    this.titleLower,
    this.titleWords,
    this.subtitleLower,
    this.breadcrumbLower,
    this.keywordsLower,
    this.conceptsLower,
  );
}

/// Fast, purely in-memory search index. Evaluates hundreds of items well under 50 ms.
class FindAnythingIndex {
  FindAnythingIndex(List<FindEntry> entries)
      : _entries = List.unmodifiable(entries),
        _indexed = [
          for (final e in entries) _build(e),
        ],
        _byId = {for (final e in entries) e.id: e};

  static const int maxRecent = 5;
  static const int maxPopular = 6;
  static const String searchUsedAnalyticsEvent = 'searchUsed';

  /// Default popular IDs in safety-first order when recent history is empty or sparse.
  static const List<String> popularIds = [
    'action:sos',
    'setting:crash_detection',
    'setting:emergency_contact',
    'setting:offline_map',
    'setting:voice',
    'action:plan_trip',
  ];

  final List<FindEntry> _entries;
  final List<_IndexedEntry> _indexed;
  final Map<String, FindEntry> _byId;

  List<FindEntry> get entries => _entries;

  static _IndexedEntry _build(FindEntry e) {
    final t = e.title.toLowerCase();
    final sub = e.subtitle.toLowerCase();
    final bc = e.breadcrumb.toLowerCase();
    final kw = [for (final k in e.keywords) k.toLowerCase()];
    final combined = '$t $sub ${kw.join(' ')}';
    final concepts = <String>{};
    for (final w in combined.split(RegExp(r'[^a-z0-9]+'))) {
      if (w.length >= 2) concepts.add(w);
    }
    return _IndexedEntry(
      e,
      t,
      t.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList(),
      sub,
      bc,
      kw,
      concepts,
    );
  }

  /// Searches all indexed items using exact, prefix, word, synonym, keyword, and subtitle matching.
  List<FindSearchResult> search(String rawQuery, {Set<FindSourceKind>? sources}) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final words = q.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final expanded = FindSynonymTable.expandTerms(q);
    final results = <FindSearchResult>[];

    for (final item in _indexed) {
      if (sources != null && !sources.contains(item.entry.source)) continue;
      final hit = _score(item, q, words, expanded);
      if (hit != null) results.add(hit);
    }

    results.sort((a, b) {
      final c = b.score.compareTo(a.score);
      if (c != 0) return c;
      // Prefer direct settings & actions ahead of guide/feature entries on score ties.
      final k = _sourcePriority(a.entry.source).compareTo(_sourcePriority(b.entry.source));
      if (k != 0) return k;
      return a.entry.title.compareTo(b.entry.title);
    });
    return results;
  }

  static int _sourcePriority(FindSourceKind s) => switch (s) {
        FindSourceKind.setting => 0,
        FindSourceKind.action => 1,
        FindSourceKind.trip => 2,
        FindSourceKind.crew => 3,
        FindSourceKind.feature => 4,
      };

  FindSearchResult? _score(_IndexedEntry item, String q, List<String> words, Set<String> expanded) {
    var score = 0;
    var reason = '';

    if (item.titleLower == q) {
      score = 1000;
      reason = 'exact';
    } else if (item.titleLower.startsWith(q)) {
      score = 850;
      reason = 'prefix';
    } else if (item.titleWords.any((w) => w.startsWith(q))) {
      score = 700;
      reason = 'word';
    } else if (words.length > 1 && words.every((w) => item.titleLower.contains(w) || item.keywordsLower.any((k) => k.contains(w)))) {
      score = 640;
      reason = 'multi-word';
    } else if (item.titleLower.contains(q)) {
      score = 520;
      reason = 'title';
    }

    if (score == 0 && item.keywordsLower.any((k) => k == q || k.startsWith(q))) {
      score = 480;
      reason = 'keyword';
    }
    if (score == 0 && item.keywordsLower.any((k) => k.contains(q))) {
      score = 410;
      reason = 'keyword';
    }
    if (score == 0 && expanded.isNotEmpty) {
      for (final term in expanded) {
        if (item.titleLower.contains(term) || item.keywordsLower.any((k) => k.contains(term)) || item.conceptsLower.contains(term)) {
          score = 360;
          reason = 'synonym';
          break;
        }
        if (item.subtitleLower.contains(term)) {
          score = 260;
          reason = 'synonym';
        }
      }
    }
    if (score == 0 && item.breadcrumbLower.contains(q)) {
      score = 220;
      reason = 'section';
    }
    if (score == 0 && item.subtitleLower.contains(q)) {
      score = 180;
      reason = 'description';
    }

    if (score == 0) return null;
    return FindSearchResult(entry: item.entry, score: score, matchReason: reason);
  }

  /// Resolves up to 5 recent entry IDs in order, ignoring missing IDs.
  List<FindEntry> recentItems(List<String> recentIds) {
    final out = <FindEntry>[];
    final seen = <String>{};
    for (final id in recentIds) {
      if (out.length >= maxRecent) break;
      final e = _byId[id];
      if (e != null && seen.add(id)) out.add(e);
    }
    return out;
  }

  /// Returns up to 6 popular safety-first items.
  List<FindEntry> popularItems({int limit = maxPopular}) {
    final out = <FindEntry>[];
    final seen = <String>{};
    for (final id in popularIds) {
      if (out.length >= limit) break;
      final e = _byId[id];
      if (e != null && seen.add(id)) out.add(e);
    }
    for (final e in _entries) {
      if (out.length >= limit) break;
      if (seen.add(e.id)) out.add(e);
    }
    return out;
  }
}

/// Pure updater for recent tapped IDs (never stores raw typed search text).
List<String> pushRecentFindId(List<String> current, String itemId, {int limit = FindAnythingIndex.maxRecent}) {
  if (itemId.isEmpty) return List.unmodifiable(current.take(limit));
  return List.unmodifiable([
    itemId,
    for (final id in current)
      if (id != itemId) id,
  ].take(limit));
}
