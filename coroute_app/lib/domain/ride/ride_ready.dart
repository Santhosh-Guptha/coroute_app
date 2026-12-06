// v3.62 negative-scenario fix C ("too many gates before a ride"): the one "Ready to ride" list. Pure Dart, so the
// order and what may block a start are tested as they ship (test/ride_ready_362_test.dart).
//
// Before it, a start could pass up to five gates in a row (phone compatibility sheet, "Complete your bike", "Riders
// helping riders", the pre-ride checklist, the Permissions page, plus the full Safety health page). With
// `redesignV362` on they are one screen; nothing about what may stop a ride changes:
//  * [ReadyLevel.blocking]: the old flow refused the ride too (safety details missing, the permissions page's
//    needed items, a phone the compatibility rules hard-block). Start stays off until fixed.
//  * [ReadyLevel.acknowledge]: safety items the old flow let a rider ride without only after an explicit "Ride
//    anyway" (failed items of the full phone check, the check still running = "Skip and ride", a feature that will
//    not work). Also emergency contact, SOS / group alert channel and crash detection: never waived silently, so
//    Start asks once, naming them.
//  * [ReadyLevel.optional]: skippable (bike details, "Riders helping riders", low battery, phone warnings, checklist).

/// What a line is about. The order here is not the order on screen ([RideReadyPlan.items] decides that).
enum ReadyItemId {
  profile,
  permissions,
  phoneBlocked,
  phoneCheckRunning,
  emergencyContact,
  sosChannel,
  crashDetection,
  safetyUnreadable,
  phoneProblem,
  bike,
  battery,
  ridersHelping,
  checklist,
  tripNote,
}

enum ReadyLevel { blocking, acknowledge, optional }

/// One problem from the phone checks (the full Safety health report, or the quick compatibility check).
class ReadyPhoneProblem {
  final String key;
  final String name;
  final String detail;

  /// A failed safety item (full check) or a feature that will not work (quick check): Start asks first.
  final bool serious;

  /// A required setting the quick check hard-blocks on (location service, location, screen-off location, background
  /// use): no ride until fixed, as on the old checks sheet ("Fix required first").
  final bool blocking;

  /// The quick check's one-tap fix ([PreRideCompatGate.applyFix]), or null (opens Safety health).
  final String? fixKey;
  const ReadyPhoneProblem({required this.key, required this.name, required this.detail, required this.serious, this.blocking = false, this.fixKey});
}

/// Everything the start flow knows before a ride (read by the screen, pure here).
class RideReadyFacts {
  final bool needsProfile;
  final bool permissionsMissing;

  /// The compatibility rules block this phone model (a required setting shows as its own blocking phone problem).
  final bool phoneBlocked;

  /// The full phone check is due (first ride, new phone or app version, permissions changed) and still running.
  final bool phoneCheckRunning;
  final List<ReadyPhoneProblem> phoneProblems;

  /// [DeviceDiagnosticService.unwaivableSafetyIssues] keys: emergency_contact, notif_sos_channel, crash_detection,
  /// or 'unreadable' (fails closed).
  final List<String> unwaivable;
  final bool bikeIncomplete;
  final bool consentDue;
  final bool checklistDue;

  /// The phone's battery when low and not charging, else null.
  final int? lowBattery;

  /// Info for this ride (after dark, weather) from the review a start skipped (Lone wolf, right now). Never blocks
  /// and never opens the screen by itself.
  final List<String> tripNotes;

  const RideReadyFacts({
    this.needsProfile = false,
    this.permissionsMissing = false,
    this.phoneBlocked = false,
    this.phoneCheckRunning = false,
    this.phoneProblems = const [],
    this.unwaivable = const [],
    this.bikeIncomplete = false,
    this.consentDue = false,
    this.checklistDue = false,
    this.lowBattery,
    this.tripNotes = const [],
  });

  RideReadyFacts copyWith({
    bool? needsProfile,
    bool? permissionsMissing,
    bool? phoneBlocked,
    bool? phoneCheckRunning,
    List<ReadyPhoneProblem>? phoneProblems,
    List<String>? unwaivable,
    bool? bikeIncomplete,
    bool? consentDue,
    bool? checklistDue,
    int? Function()? lowBattery,
    List<String>? tripNotes,
  }) =>
      RideReadyFacts(
        needsProfile: needsProfile ?? this.needsProfile,
        permissionsMissing: permissionsMissing ?? this.permissionsMissing,
        phoneBlocked: phoneBlocked ?? this.phoneBlocked,
        phoneCheckRunning: phoneCheckRunning ?? this.phoneCheckRunning,
        phoneProblems: phoneProblems ?? this.phoneProblems,
        unwaivable: unwaivable ?? this.unwaivable,
        bikeIncomplete: bikeIncomplete ?? this.bikeIncomplete,
        consentDue: consentDue ?? this.consentDue,
        checklistDue: checklistDue ?? this.checklistDue,
        lowBattery: lowBattery != null ? lowBattery() : this.lowBattery,
        tripNotes: tripNotes ?? this.tripNotes,
      );
}

/// One line on the "Ready to ride" screen.
class ReadyItem {
  final ReadyItemId id;
  final ReadyLevel level;
  final String title;
  final String detail;

  /// The fix button's words, or null (no fix, for example a low battery).
  final String? action;

  /// Stable per line (widget keys), e.g. `ready_crashDetection`, `ready_phoneProblem_gps`.
  final String key;

  const ReadyItem({required this.id, required this.level, required this.title, required this.detail, this.action, required this.key});
}

class RideReadyPlan {
  RideReadyPlan._();

  /// The full check's own item for each non-waivable key (checks show once).
  static const Map<String, String> _fullCheckKeyOf = {
    'emergency_contact': 'sos_contact',
    'notif_sos_channel': 'notif_safety_channels',
    'crash_detection': 'crash_setting',
  };

  /// Phone problems the red permissions line already covers (quick check and full check keys).
  static const Set<String> _permissionKeys = {
    'location_permission',
    'background_tracking',
    'permission_in_use',
    'permission_background',
    'notif_permission',
  };

  static bool _shownElsewhere(ReadyPhoneProblem p, RideReadyFacts f) {
    if (_fullCheckKeyOf.containsKey(p.key) && f.unwaivable.contains(p.key)) return true;
    for (final e in _fullCheckKeyOf.entries) {
      if (p.key == e.value && f.unwaivable.contains(e.key)) return true;
    }
    if (p.key == 'sos_contact' && f.needsProfile) return true;
    // Still blocking through the permissions line (which stays red until they are allowed).
    return f.permissionsMissing && _permissionKeys.contains(p.key);
  }

  /// The lines, safety first: blocking, then items Start asks about, then the optional ones.
  static List<ReadyItem> items(RideReadyFacts f) {
    ReadyItem item(ReadyItemId id, ReadyLevel level, String title, String detail, String? action, [String? sub]) =>
        ReadyItem(id: id, level: level, title: title, detail: detail, action: action, key: 'ready_${id.name}${sub == null ? '' : '_$sub'}');
    final all = <ReadyItem>[
      if (f.needsProfile)
        item(ReadyItemId.profile, ReadyLevel.blocking, 'Add your safety details', 'Your phone number and an emergency contact.', 'Add details'),
      if (f.permissionsMissing)
        item(ReadyItemId.permissions, ReadyLevel.blocking, 'Allow location and alerts', 'SOS and your group need them during the ride.', 'Allow'),
      if (f.phoneBlocked)
        item(ReadyItemId.phoneBlocked, ReadyLevel.blocking, 'This phone cannot run ride safety', 'Open Safety health to see why and what to do.', 'Check'),
      for (final p in f.phoneProblems)
        if (p.blocking && !_shownElsewhere(p, f)) item(ReadyItemId.phoneProblem, ReadyLevel.blocking, p.name, p.detail, 'Fix', p.key),
      // The profile line already covers a missing contact; a wrong one (own number, too short) shows here.
      if (f.unwaivable.contains('emergency_contact') && !f.needsProfile)
        item(ReadyItemId.emergencyContact, ReadyLevel.acknowledge, 'Emergency contact', 'Check it: an SOS or crash text needs someone to reach.', 'Edit'),
      if (f.unwaivable.contains('notif_sos_channel'))
        item(ReadyItemId.sosChannel, ReadyLevel.acknowledge, 'SOS and group alerts are muted', 'Turn their sound back on so an alert can reach you.', 'Fix'),
      if (f.unwaivable.contains('crash_detection'))
        item(ReadyItemId.crashDetection, ReadyLevel.acknowledge, 'Crash detection is off', 'If you crash, nobody is alerted.', 'Turn on'),
      if (f.unwaivable.contains('unreadable'))
        item(ReadyItemId.safetyUnreadable, ReadyLevel.acknowledge, 'Safety items not checked', 'Open Safety health to check them.', 'Check'),
      if (f.phoneCheckRunning)
        item(ReadyItemId.phoneCheckRunning, ReadyLevel.acknowledge, 'Checking your phone', 'GPS, sensors, alerts and SOS. About 10 seconds.', null),
      for (final p in f.phoneProblems)
        if (!p.blocking && !_shownElsewhere(p, f))
          item(ReadyItemId.phoneProblem, p.serious ? ReadyLevel.acknowledge : ReadyLevel.optional, p.name, p.detail, 'Fix', p.key),
      if (f.bikeIncomplete)
        item(ReadyItemId.bike, ReadyLevel.optional, 'Complete your bike', 'Your group sees its shape and colour on the map.', 'Add'),
      if (f.lowBattery != null)
        item(ReadyItemId.battery, ReadyLevel.optional, 'Battery ${f.lowBattery}%', 'Charge the phone or bring a power bank.', null),
      if (f.consentDue)
        item(ReadyItemId.ridersHelping, ReadyLevel.optional, 'Riders helping riders', 'How nearby riders can help after a crash.', 'Read'),
      if (f.checklistDue)
        item(ReadyItemId.checklist, ReadyLevel.optional, 'Pre-ride checklist', 'Fuel, helmet, documents.', 'Open'),
      for (var i = 0; i < f.tripNotes.length; i++)
        item(ReadyItemId.tripNote, ReadyLevel.optional, 'For this ride', f.tripNotes[i], null, '$i'),
    ];
    int rank(ReadyLevel l) => l.index;
    // A stable sort by level keeps the order above inside each level.
    final indexed = [for (var i = 0; i < all.length; i++) (i, all[i])];
    indexed.sort((a, b) {
      final c = rank(a.$2.level).compareTo(rank(b.$2.level));
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    return [for (final e in indexed) e.$2];
  }

  /// No screen at all when nothing but the checklist or ride info notes are listed (they never stop a start; they show
  /// as optional lines when the screen opens for another reason; the notes then go in a short start note).
  static bool needsScreen(List<ReadyItem> items) => items.any((i) => i.id != ReadyItemId.checklist && i.id != ReadyItemId.tripNote);

  /// v3.62 fix C: the one short start note for [notes] when no screen showed them (null when there are none).
  static String? startNote(List<String> notes) {
    final clean = [for (final n in notes) if (n.trim().isNotEmpty) n.trim()];
    return clean.isEmpty ? null : clean.join('\n');
  }

  /// Start is off while a blocking line is left.
  static bool canStart(List<ReadyItem> items) => !items.any((i) => i.level == ReadyLevel.blocking);

  /// The lines Start names in its one "Ride without these?" question.
  static List<ReadyItem> toAcknowledge(List<ReadyItem> items) => [for (final i in items) if (i.level == ReadyLevel.acknowledge) i];
}
