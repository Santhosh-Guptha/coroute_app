import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'garage_service.dart';
import 'notification_inbox_store.dart';
import 'private_places_store.dart';
import 'saved_places_store.dart';

/// v3.62 negative scenarios, part B #21: the account was deleted, blocked or put on hold while signed in. A normal
/// sign-out keeps each rider's garage, saved places and privacy zones on the phone (stored per rider, back at the
/// next sign-in); for an account that ended they are removed with the rider's notification history and commute
/// reminders. Runs after the sign-out wipe (AuthService), so only once nothing safety related runs any more.
/// Emergency contact and Medical ID are not touched (they work without an account). Never throws.
class AccountDataPurge {
  AccountDataPurge._();

  /// Every stored key of [riderId]'s per-rider data.
  static List<String> keysOf(String riderId) => [
        ...GarageService.riderKeys(riderId),
        ...SavedPlacesStore.riderKeys(riderId),
        ...PrivatePlacesStore.riderKeys(riderId),
      ];

  static Future<void> forgetRider(String riderId) async {
    if (riderId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in keysOf(riderId)) {
        await prefs.remove(k);
      }
    } catch (e) {
      debugPrint('account purge note: $e');
    }
    try {
      await NotificationInboxStore.shared.clearFor(riderId);
    } catch (_) {}
    await SavedPlacesStore.cancelAllReminders();
  }
}
