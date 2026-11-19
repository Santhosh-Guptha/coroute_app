/// v3.64 B3 cockpit rebuild split: the ride screen rebuilds when the ride changes (positions arrive 1-2 times a
/// second). Most map layers (tiles, ridden track, route, stops, places on the route) do not change with a rider's
/// position. [LayerMemo] hands back the SAME layer object while its inputs are unchanged, so Flutter skips rebuilding
/// that whole layer subtree (an identical widget is not rebuilt).
///
/// Inputs are compared element by element with `==`: numbers, strings, booleans, colours and records compare by
/// value; lists, maps and model objects compare by identity (the cockpit keeps them identity-stable until they change).
///
/// Never memoize a safety layer (SOS, crash, rider down, incidents, rider markers): those must rebuild every time.
/// Pure Dart (no Flutter import), so it is tested without the SDK.
class LayerMemo<T> {
  LayerMemo({this.maxSlots = 32});

  final int maxSlots;
  final Map<String, (List<Object?>, T)> _slots = {};
  int _hits = 0;
  int _builds = 0;

  /// The cached value for [slot] when [inputs] equal the last ones, else a fresh [build] (stored).
  T of(String slot, List<Object?> inputs, T Function() build) {
    final cached = _slots[slot];
    if (cached != null && sameInputs(cached.$1, inputs)) {
      _hits++;
      return cached.$2;
    }
    final value = build();
    _builds++;
    if (cached == null && _slots.length >= maxSlots) _slots.remove(_slots.keys.first);
    _slots[slot] = (List<Object?>.unmodifiable(inputs), value);
    return value;
  }

  /// Element-wise `==` (identity for lists / maps / objects without their own `==`).
  static bool sameInputs(List<Object?> a, List<Object?> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i], y = b[i];
      if (identical(x, y)) continue;
      if (x is List || x is Map || x is Set || y is List || y is Map || y is Set) return false; // identity only
      if (x != y) return false;
    }
    return true;
  }

  void clear() => _slots.clear();

  /// Diagnostics: how often a layer was reused vs rebuilt.
  int get hits => _hits;
  int get builds => _builds;
}
