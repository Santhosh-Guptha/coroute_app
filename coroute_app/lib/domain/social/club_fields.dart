// v3.62 club fields from the gateway build notes, round 2 (docs/design/v3.62_redesign/CONTRACT_v3.62.md): the club
// look, the cover and its framing, house rules, the pinned chat message, "Meets N of M" on a join request, the
// Discover sort, and the club Road points total. Pure Dart.
//
// Every shape is read defensively: a field the gateway leaves out (its switch off) reads as "not set", never as a
// blank or a 0. The error codes of the club routes map to plain words here, so every screen says the same thing.

int? _int(Object? v) => v is num && v.isFinite ? v.toInt() : null;
double? _num(Object? v) => v is num && v.isFinite ? v.toDouble() : (v is String ? double.tryParse(v) : null);
String? _str(Object? v) {
  final s = v is String ? v.trim() : null;
  return s == null || s.isEmpty ? null : s;
}

String? _avatarPath(Object? v) {
  final s = v?.toString() ?? '';
  return s.startsWith('/api/avatars/') ? s : null;
}

/// The stamp inks a club can pick (the gateway's `STAMP_INKS`, equal to the road_cred `UNLOCKS` stampInk ids).
enum ClubInk {
  teal('teal', 'Deep teal ink'),
  rust('rust', 'Rust ink'),
  gold('gold', 'Gold ink');

  const ClubInk(this.wire, this.label);
  final String wire;
  final String label;

  static ClubInk? parse(Object? v) {
    for (final i in values) {
      if (i.wire == v) return i;
    }
    return null;
  }
}

/// The club page accents (the Club_EditClub board's names; the gateway's `ACCENTS`).
enum ClubAccent {
  sunrise('sunrise', 'Sunrise'),
  monsoon('monsoon', 'Monsoon'),
  night('night', 'Night ride');

  const ClubAccent(this.wire, this.label);
  final String wire;
  final String label;

  static ClubAccent? parse(Object? v) {
    for (final a in values) {
      if (a.wire == v) return a;
    }
    return null;
  }
}

/// `look = { stampInk, ringText ≤ 28, accent }`. Null items are "the default".
class ClubLook {
  const ClubLook({this.ink, this.ringText, this.accent});
  final ClubInk? ink;
  final String? ringText;
  final ClubAccent? accent;

  static const int ringTextMax = 28;
  static const ClubLook none = ClubLook();

  bool get isDefault => ink == null && ringText == null && accent == null;

  static ClubLook fromJson(Object? j) {
    if (j is! Map) return none;
    final ring = _str(j['ringText']);
    return ClubLook(
      ink: ClubInk.parse(j['stampInk']),
      ringText: ring == null ? null : (ring.length > ringTextMax ? ring.substring(0, ringTextMax) : ring),
      accent: ClubAccent.parse(j['accent']),
    );
  }

  /// The PATCH body: every item, nulls included (a null resets that item; the gateway merges the rest).
  Map<String, Object?> toJson() => {'stampInk': ink?.wire, 'ringText': ringText, 'accent': accent?.wire};

  ClubLook copyWith({ClubInk? ink, bool clearInk = false, String? ringText, bool clearRing = false, ClubAccent? accent, bool clearAccent = false}) => ClubLook(
        ink: clearInk ? null : (ink ?? this.ink),
        ringText: clearRing ? null : (ringText ?? this.ringText),
        accent: clearAccent ? null : (accent ?? this.accent),
      );

  /// Why [text] cannot be the ring text (checked again by the gateway's public text filter), or null.
  static String? ringProblem(String text) {
    final t = text.trim();
    if (t.length > ringTextMax) return 'Keep the ring text to $ringTextMax characters.';
    if (RegExp(r'\d[\d\s-]{7,}\d').hasMatch(t)) return "Ring text can't have phone numbers.";
    if (RegExp(r'(https?://|www\.|@[a-z0-9_.-]{2,})', caseSensitive: false).hasMatch(t)) return "Ring text can't have links or @handles.";
    return null;
  }

  @override
  bool operator ==(Object other) => other is ClubLook && other.ink == ink && other.ringText == ringText && other.accent == accent;

  @override
  int get hashCode => Object.hash(ink, ringText, accent);
}

/// Cover framing `{ zoom 1..8, x 0..1, y 0..1 }`: x and y are the centre of the frame as a share of the picture.
class CoverCrop {
  const CoverCrop({this.zoom = 1, this.x = 0.5, this.y = 0.5});
  final double zoom;
  final double x;
  final double y;

  static const double maxZoom = 8;
  static const CoverCrop centre = CoverCrop();

  /// The cover frame on the boards (390 × 150).
  static const double aspect = 390 / 150;

  /// Clamped so the gateway never answers BAD_CROP, and the frame never shows past the picture's edge.
  static CoverCrop clamped(double zoom, double x, double y) {
    final z = (zoom.isFinite ? zoom : 1.0).clamp(1.0, maxZoom);
    final half = 0.5 / z;
    double edge(double v) => (v.isFinite ? v : 0.5).clamp(half, 1 - half);
    return CoverCrop(zoom: _round(z), x: _round(edge(x)), y: _round(edge(y)));
  }

  static double _round(double v) => (v * 10000).round() / 10000;

  /// `crop: null` (or anything broken) is the default framing.
  static CoverCrop fromJson(Object? j) {
    if (j is! Map) return centre;
    return clamped(_num(j['zoom']) ?? 1, _num(j['x']) ?? 0.5, _num(j['y']) ?? 0.5);
  }

  Map<String, Object> toJson() => {'zoom': zoom, 'x': x, 'y': y};

  /// `?zoom=&x=&y=` for POST /crews/:id/cover (the body is the picture).
  String get query => 'zoom=$zoom&x=$x&y=$y';

  /// From the cover screen's pan and zoom: a child the size of the frame ([w] × [h]) drawn at `scale * p + (tx, ty)`.
  /// The frame's centre in the child, as a share of the child.
  static CoverCrop fromView({required double scale, required double tx, required double ty, required double w, required double h}) {
    if (w <= 0 || h <= 0 || scale <= 0) return centre;
    return clamped(scale, (w / 2 - tx) / (scale * w), (h / 2 - ty) / (scale * h));
  }

  /// The other way: the scale and translation that put (x, y) in the middle of a [w] × [h] frame.
  ({double scale, double tx, double ty}) toView(double w, double h) {
    final c = clamped(zoom, x, y);
    return (scale: c.zoom, tx: w / 2 - c.zoom * c.x * w, ty: h / 2 - c.zoom * c.y * h);
  }

  @override
  bool operator ==(Object other) => other is CoverCrop && other.zoom == zoom && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(zoom, x, y);
}

/// `cover: { url, crop, updatedAt } | null`.
class ClubCover {
  const ClubCover({required this.url, this.crop = CoverCrop.centre, this.updatedAt = 0});
  final String url;
  final CoverCrop crop;
  final int updatedAt;

  static ClubCover? fromJson(Object? j) {
    if (j is! Map) return null;
    final url = _avatarPath(j['url']);
    if (url == null) return null;
    return ClubCover(url: url, crop: CoverCrop.fromJson(j['crop']), updatedAt: _int(j['updatedAt']) ?? 0);
  }
}

/// `houseRules: { rules[], requireAccept, updatedAt }`.
class ClubHouseRules {
  const ClubHouseRules({this.rules = const [], this.requireAccept = false, this.updatedAt = 0});
  final List<String> rules;
  final bool requireAccept;
  final int updatedAt;

  static const int maxRules = 10;
  static const int maxLength = 140;
  static const ClubHouseRules none = ClubHouseRules();

  bool get isEmpty => rules.isEmpty;

  /// A rider must tick "I have read the rules" before joining.
  bool get mustAccept => requireAccept && rules.isNotEmpty;

  static ClubHouseRules fromJson(Object? j) {
    if (j is! Map) return none;
    final raw = j['rules'];
    final rules = <String>[
      if (raw is List)
        for (final r in raw.take(maxRules))
          if (_str(r is Map ? r['text'] : r) case final t?) t.length > maxLength ? t.substring(0, maxLength) : t,
    ];
    return ClubHouseRules(rules: rules, requireAccept: j['requireAccept'] == true, updatedAt: _int(j['updatedAt']) ?? 0);
  }
}

/// The house rules being edited (Club_EditClub and Club_RuleSheet): up to 10, in order, with move and remove.
class HouseRulesDraft {
  const HouseRulesDraft(this.rules);
  final List<String> rules;

  bool get full => rules.length >= ClubHouseRules.maxRules;

  HouseRulesDraft add(String text) => full ? this : HouseRulesDraft([...rules, text.trim()]);

  HouseRulesDraft replace(int i, String text) => i < 0 || i >= rules.length ? this : HouseRulesDraft([for (var k = 0; k < rules.length; k++) k == i ? text.trim() : rules[k]]);

  HouseRulesDraft removeAt(int i) => i < 0 || i >= rules.length ? this : HouseRulesDraft([...rules]..removeAt(i));

  HouseRulesDraft insertAt(int i, String text) => full ? this : HouseRulesDraft([...rules]..insert(i.clamp(0, rules.length), text));

  /// Moves rule [i] one place up (-1) or down (+1); edges change nothing.
  HouseRulesDraft move(int i, int by) {
    final j = i + by;
    if (i < 0 || i >= rules.length || j < 0 || j >= rules.length) return this;
    final next = [...rules];
    final r = next.removeAt(i);
    next.insert(j, r);
    return HouseRulesDraft(next);
  }

  bool sameAs(List<String> other) => other.length == rules.length && [for (var i = 0; i < rules.length; i++) other[i] == rules[i]].every((x) => x);
}

/// The pinned club chat message: `{ messageId, text, at, from: {username, displayName, avatarUrl}, pinnedAt, pinnedBy }`.
class PinnedMessage {
  const PinnedMessage({required this.messageId, required this.text, this.at = 0, this.fromUsername = '', this.fromName = '', this.fromAvatar, this.pinnedAt = 0, this.pinnedBy});
  final String messageId;
  final String text;
  final int at;
  final String fromUsername;
  final String fromName;
  final String? fromAvatar;
  final int pinnedAt;
  final String? pinnedBy;

  String get fromLabel => fromName.isNotEmpty ? fromName : (fromUsername.isNotEmpty ? fromUsername : 'Former rider');

  static PinnedMessage? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['messageId']);
    if (id == null) return null;
    final from = j['from'] is Map ? j['from'] as Map : const {};
    return PinnedMessage(
      messageId: id,
      text: j['text']?.toString() ?? '',
      at: _int(j['at']) ?? 0,
      fromUsername: from['username']?.toString() ?? '',
      fromName: from['displayName']?.toString() ?? '',
      fromAvatar: _avatarPath(from['avatarUrl']),
      pinnedAt: _int(j['pinnedAt']) ?? 0,
      pinnedBy: _str(j['pinnedBy']),
    );
  }
}

/// "Meets 4 of 4" on a join request (counts only, never the rider's numbers).
class RequestEligibility {
  const RequestEligibility({required this.meets, required this.of, required this.qualifies});
  final int meets;
  final int of;
  final bool qualifies;

  String get line => 'Meets $meets of $of';

  static RequestEligibility? fromJson(Object? j) {
    if (j is! Map) return null;
    final m = _int(j['meets']), o = _int(j['of']);
    if (m == null || o == null || o <= 0) return null;
    return RequestEligibility(meets: m.clamp(0, o), of: o, qualifies: j['qualifies'] == true);
  }
}

/// GET /communities/discover `sort` (no "closest": clubs have no stored location).
enum DiscoverSort {
  members('members', 'Most riders'),
  active('active', 'Most active'),
  friends('friends', 'Friends in it'),
  newest('new', 'Newest');

  const DiscoverSort(this.wire, this.label);
  final String wire;
  final String label;
}

/// GET /crews/:id/road-cred `roadPoints: { total, month, countedMembers, hiddenMembers }`.
class ClubPoints {
  const ClubPoints({required this.total, this.month = 0, this.countedMembers = 0, this.hiddenMembers = 0});
  final int total;
  final int month;
  final int countedMembers;
  final int hiddenMembers;

  static ClubPoints? fromJson(Object? j) {
    if (j is! Map) return null;
    final t = _int(j['total']);
    if (t == null) return null;
    return ClubPoints(total: t < 0 ? 0 : t, month: _int(j['month']) ?? 0, countedMembers: _int(j['countedMembers']) ?? 0, hiddenMembers: _int(j['hiddenMembers']) ?? 0);
  }

  /// "3 riders keep their points private" (null when nobody does).
  String? get hiddenLine => hiddenMembers <= 0 ? null : (hiddenMembers == 1 ? '1 rider keeps their points private' : '$hiddenMembers riders keep their points private');
}

/// A refusal of a club call, in plain words, with the gateway's `code`, `reason`, `key` and `index` kept.
class ClubFieldError {
  const ClubFieldError(this.message, {this.code, this.reason, this.key, this.index, this.status = 0, this.houseRules});
  final String message;
  final String? code;
  final String? reason;
  final String? key;

  /// For BAD_RULE and TEXT_NOT_ALLOWED on a house rule: which rule (0-based).
  final int? index;
  final int status;

  /// For 409 RULES_NOT_ACCEPTED: the rules to show.
  final ClubHouseRules? houseRules;

  static String _textWhy(String? reason, String what, int max) => switch (reason) {
        'TOO_LONG' => '$what can be up to $max characters.',
        'NUMBER' => "$what can't have phone numbers.",
        'LINK' => "$what can't have links, e-mail addresses or @handles.",
        'LANGUAGE' => '$what: please change the wording.',
        'EMPTY' => '$what is empty. Write it or remove it.',
        _ => '$what is not valid.',
      };

  /// The plain words for a gateway refusal; [fallback] (the gateway's own message) when the code is not one of ours.
  static ClubFieldError from({required int status, String? code, String? reason, Map<String, dynamic>? body, required String fallback}) {
    final key = _str(body?['key']);
    final index = _int(body?['index']);
    final hr = body != null && body['houseRules'] is Map ? ClubHouseRules.fromJson(body['houseRules']) : null;
    final msg = switch (code) {
      'BAD_LOOK' => key == 'accent' ? 'Pick one of the listed accents.' : 'Pick one of the listed stamp inks.',
      'RING_TEXT' => _textWhy(reason, 'Ring text', ClubLook.ringTextMax),
      'BAD_RULE' => index == null ? 'A house rule is not valid.' : _textWhy(reason, 'Rule ${index + 1}', ClubHouseRules.maxLength),
      'TOO_MANY_RULES' => 'A club can have up to ${ClubHouseRules.maxRules} house rules.',
      'BAD_CITY' => _textWhy(reason, 'The city', 40),
      // v3.62 negative-scenario fixes 13 / 31: a city that is an address; abusive words (the word is never named).
      'CITY_TOO_EXACT' => 'Town or city only, please: no house numbers, pin codes or street names.',
      'TEXT_NOT_ALLOWED' when index != null => _textWhy('LANGUAGE', 'Rule ${index + 1}', ClubHouseRules.maxLength),
      'TEXT_NOT_ALLOWED' when key == 'ringText' => _textWhy('LANGUAGE', 'Ring text', ClubLook.ringTextMax),
      'TEXT_NOT_ALLOWED' => fallback.trim().isNotEmpty ? fallback : 'Please change the wording: some words are not allowed on CoRoute.',
      'BAD_CROP' => "That framing didn't work. Reset it and try again.",
      'NO_COVER' => 'Add a cover photo first.',
      'PHOTO_TOO_LARGE' => 'This picture is too large (up to 2 MB). Pick a smaller one.',
      'UNSUPPORTED_PHOTO' => 'Use a JPEG, PNG or WebP picture.',
      'RULES_NOT_ACCEPTED' => 'Read the house rules and tick the box to join.',
      'NO_RULES' => 'This club has no house rules yet.',
      'NOT_CREW_ADMIN' => 'Only the club admin and co-admins can change this.',
      'CLUB_MANAGED' => "The club's organiser changes its name and about.",
      'BAD_SORT' || 'FEATURE_OFF' => "This isn't available right now.",
      'NOT_FOUND' when status == 404 => 'That is not there any more.',
      _ => fallback,
    };
    return ClubFieldError(msg, code: code, reason: reason, key: key, index: index, status: status, houseRules: hr);
  }
}
