/// v3.57.7 pre-ride checklist of a planned trip (gateway PUT /trips/:id/checklist, /checks, POST /nudge). Pure Dart.
/// The host builds the list (from a template or their own items) and marks some items Required; every rider ticks
/// their own copy. A missing required item never blocks Start (safety is never gated); the rider gets reminders.
class ChecklistItem {
  final String id;
  final String text;
  final bool required;

  /// Items CoRoute can check itself: 'contact' (an emergency contact is set), 'medical' (Medical ID filled), ''.
  final String auto;

  /// v3.62 trip planner carry list: gear | docs | medical | tools | rain | pillion | other ('' on older lists).
  final String category;
  const ChecklistItem({required this.id, required this.text, this.required = false, this.auto = '', this.category = ''});

  static const Set<String> categories = {'gear', 'docs', 'medical', 'tools', 'rain', 'pillion', 'other'};

  static ChecklistItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}';
    final text = '${raw['text'] ?? ''}'.trim();
    if (!RegExp(r'^[a-z0-9]{1,12}$').hasMatch(id) || text.length < 2) return null;
    final auto = '${raw['auto'] ?? ''}';
    final cat = '${raw['category'] ?? ''}';
    return ChecklistItem(
      id: id,
      text: text.length > TripChecklist.maxText ? text.substring(0, TripChecklist.maxText) : text,
      required: raw['required'] == true,
      auto: auto == 'contact' || auto == 'medical' ? auto : '',
      category: categories.contains(cat) ? cat : '',
    );
  }

  Map<String, Object?> toJson() => {'id': id, 'text': text, 'required': required, if (auto.isNotEmpty) 'auto': auto, if (category.isNotEmpty) 'category': category};

  ChecklistItem copyWith({String? text, bool? required, String? category}) =>
      ChecklistItem(id: id, text: text ?? this.text, required: required ?? this.required, auto: auto, category: category ?? this.category);

  @override
  bool operator ==(Object other) =>
      other is ChecklistItem && other.id == id && other.text == text && other.required == required && other.auto == auto && other.category == category;
  @override
  int get hashCode => Object.hash(id, text, required, auto, category);
}

/// One rider's progress: done of total, and the required items still open.
class ChecklistReadiness {
  final int done;
  final int total;
  final List<String> requiredOpen;
  const ChecklistReadiness({this.done = 0, this.total = 0, this.requiredOpen = const []});

  static ChecklistReadiness? fromJson(Object? raw) {
    if (raw is! Map) return null;
    int n(Object? v) => v is num ? v.toInt() : 0;
    final open = raw['requiredOpen'];
    return ChecklistReadiness(done: n(raw['done']), total: n(raw['total']), requiredOpen: open is List ? [for (final o in open.take(TripChecklist.maxItems)) '$o'] : const []);
  }

  bool get ready => total > 0 && done >= total;
  bool get requiredMissing => requiredOpen.isNotEmpty;

  /// "6/6", "4/6, 1 required missing".
  String get label => total == 0
      ? ''
      : requiredOpen.isEmpty
          ? 'checklist $done/$total'
          : '$done/$total, ${requiredOpen.length} required missing';
}

class ChecklistTemplate {
  final String name;
  final List<ChecklistItem> items;
  const ChecklistTemplate(this.name, this.items);
}

class TripChecklist {
  TripChecklist._();

  /// v3.62 trip planner: up to 40 items (carry list with categories; owner, 6 Dec 2026). The gateway's cap matches.
  static const int maxItems = 40;
  static const int maxText = 60;

  static const ChecklistItem _gear = ChecklistItem(id: 'gear', text: 'Helmet and riding gear', required: true);
  static const ChecklistItem _docs = ChecklistItem(id: 'docs', text: 'Licence, RC and insurance', required: true);
  static const ChecklistItem _contact = ChecklistItem(id: 'contact', text: 'Emergency contact set in CoRoute', required: true, auto: 'contact');
  static const ChecklistItem _tyres = ChecklistItem(id: 'tyres', text: 'Tyres and brakes checked');
  static const ChecklistItem _fuel = ChecklistItem(id: 'fuel', text: 'Full tank before the meeting point');
  static const ChecklistItem _charge = ChecklistItem(id: 'charge', text: 'Phone charged, power bank');

  static const List<ChecklistTemplate> templates = [
    ChecklistTemplate('Long trip', [_gear, _docs, _contact, _tyres, _fuel, ChecklistItem(id: 'medical', text: 'Medical ID filled in', auto: 'medical'), _charge, ChecklistItem(id: 'tools', text: 'Puncture kit and chain lube')]),
    ChecklistTemplate('Day ride', [_gear, _docs, _contact, _tyres, _fuel, _charge]),
    ChecklistTemplate('Rain', [_gear, _contact, ChecklistItem(id: 'rainsuit', text: 'Rain suit and covers', required: true), ChecklistItem(id: 'visor', text: 'Anti-fog visor or pinlock'), ChecklistItem(id: 'drybag', text: 'Phone and papers in a dry bag')]),
    ChecklistTemplate('Night', [_gear, _contact, ChecklistItem(id: 'lights', text: 'Lights and indicators work', required: true), ChecklistItem(id: 'reflect', text: 'Reflective jacket or strips'), _charge]),
  ];

  /// What blocks adding / renaming an item (null = fine). Mirrors the gateway's cleaner.
  static String? textError(String raw, {Iterable<ChecklistItem> existing = const [], String? exceptId}) {
    final t = raw.trim();
    if (t.length < 2) return 'Write the item.';
    if (t.length > maxText) return 'Keep it under $maxText characters.';
    if (RegExp(r'https?:|www\.|@|\d{7,}', caseSensitive: false).hasMatch(t)) return 'No links, e-mails or phone numbers.';
    if (existing.any((i) => i.id != exceptId && i.text.toLowerCase() == t.toLowerCase())) return 'That item is already on the list.';
    return null;
  }

  /// A new item id that is not used yet.
  static String newId(Iterable<ChecklistItem> existing, int seed) {
    final used = {for (final i in existing) i.id};
    var n = seed.abs();
    while (true) {
      final id = 'u${n.toRadixString(36)}';
      final clipped = id.length > 12 ? id.substring(0, 12) : id;
      if (!used.contains(clipped)) return clipped;
      n++;
    }
  }

  /// Readiness of ticks against a list (the app's own copy, e.g. before the gateway answered).
  static ChecklistReadiness readinessOf(List<ChecklistItem> items, Map<String, bool> checks) => ChecklistReadiness(
        done: items.where((i) => checks[i.id] == true).length,
        total: items.length,
        requiredOpen: [for (final i in items) if (i.required && checks[i.id] != true) i.text],
      );

  /// Items CoRoute ticks by itself for this rider (emergency contact set, Medical ID filled).
  static Set<String> autoTicks(List<ChecklistItem> items, {required bool hasContact, required bool hasMedical}) => {
        for (final i in items)
          if ((i.auto == 'contact' && hasContact) || (i.auto == 'medical' && hasMedical)) i.id,
      };

  /// The line under Start ride for the host (null = everyone ready or no checklist). Never blocks the start.
  static String? startHint(Map<String, ChecklistReadiness> byRider) {
    final missing = [for (final e in byRider.entries) if (e.value.requiredMissing) e.key];
    if (missing.isEmpty) return null;
    final who = missing.length == 1 ? missing.first : '${missing.length} riders';
    final verb = missing.length == 1 ? 'is' : 'are';
    return '$who $verb missing a required item. You can still start; they get a reminder.';
  }

  /// Parses the gateway list.
  static List<ChecklistItem> listFrom(Object? raw) =>
      raw is List ? [for (final r in raw.take(maxItems)) ?ChecklistItem.fromJson(r)] : const [];

  /// Parses my ticks {id: true}.
  static Map<String, bool> checksFrom(Object? raw) =>
      raw is Map ? {for (final e in raw.entries) if (e.value == true) '${e.key}': true} : const {};
}
