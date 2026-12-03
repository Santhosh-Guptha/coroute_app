// v3.62 plumbing: the riding-voice strings never redefine safety texts or use money words, the five new switches
// are default OFF, and the offline layer queues only the safe writes and never caches other riders' Road cred.
import 'package:coroute_app/core/l10n/l10n.dart';
import 'package:coroute_app/core/l10n/strings_core.dart';
import 'package:coroute_app/core/l10n/strings_safety.dart';
import 'package:coroute_app/core/l10n/strings_screens.dart';
import 'package:coroute_app/core/l10n/strings_v362.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/domain/net/offline_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('riding-voice strings', () {
    final en = v362Strings['en']!;

    test('every key is v362.*, none shadows a core, safety or screen text', () {
      for (final k in en.keys) {
        expect(k.startsWith('v362.'), isTrue, reason: k);
        for (final t in [coreStrings, safetyStrings, screenStrings]) {
          for (final lang in t.values) {
            expect(lang.containsKey(k), isFalse, reason: k);
          }
        }
      }
      expect(identical(L10n.tables.last, v362Strings), isTrue);
    });

    test('no safety keys and no money words', () {
      final safetyKey = RegExp(r'\.(sos|crash|emergency|medical|notif|prompt)(\.|$)', caseSensitive: false);
      final money = RegExp(r'(razorpay|₹|\bINR\b|price|pricing|per month|upgrade|purchase|\bbuy\b|\bbuying\b|checkout|coupon|discount|renew|payment|prize)', caseSensitive: false);
      en.forEach((k, v) {
        expect(safetyKey.hasMatch(k), isFalse, reason: k);
        expect(money.hasMatch(v), isFalse, reason: '$k: $v');
        expect(v.trim(), isNotEmpty, reason: k);
      });
    });

    test('looked up through L10n with placeholders', () {
      expect(L10n.t('v362.rc.levelUp.title', {'name': 'Road captain'}, 'en'), 'Road captain unlocked!');
      expect(L10n.t('v362.rc.hub.title', const {}, 'hi'), 'Road cred');
    });
  });

  group('switches', () {
    test('the five v3.62 switches are default ON (owner, 3 Dec 2026) and the admin can still switch them off', () {
      for (final id in ['roadCred', 'ridingPrivacy', 'clubJoinRules', 'reviewsV2', 'redesignV362']) {
        expect(FeatureFlagsService.defaultOffIds, isNot(contains(id)));
        expect(FeatureFlagsService.lockedIds, isNot(contains(id)));
        expect(FeatureFlagsService.isOnIn(const {}, id), isTrue, reason: id);
        expect(FeatureFlagsService.isOnIn({id: false}, id), isFalse, reason: id);
      }
      FeatureFlagsService.instance = null;
      expect(FeatureFlagsService.on('roadCred'), isTrue);
    });
  });

  group('offline layer', () {
    test('safe writes wait offline (last answer wins)', () {
      expect(OfflinePolicy.writeRule('PUT', '/me/road-cred/privacy')!.merge, WriteMerge.lastWins);
      expect(OfflinePolicy.writeRule('PUT', '/me/road-cred/pins')!.merge, WriteMerge.lastWins);
      expect(OfflinePolicy.writeRule('PUT', '/me/road-cred/equip')!.merge, WriteMerge.merge);
      expect(OfflinePolicy.writeRule('POST', '/places/reviews/r1/helpful')!.coalesceKey, 'helpful:r1');
    });

    test('delete, restore, report, reveal, join rules and challenges are never queued', () {
      for (final (m, p) in [
        ('DELETE', '/places/reviews/r1'),
        ('POST', '/places/reviews/r1/restore'),
        ('POST', '/places/reviews/r1/report'),
        ('POST', '/me/road-cred/reveal/b1'),
        ('PUT', '/crews/c1/join-rules'),
        ('POST', '/crews/c1/eligibility/remind'),
        ('POST', '/me/challenges/ch1/join'),
      ]) {
        expect(OfflinePolicy.writeRule(m, p), isNull, reason: '$m $p');
      }
    });

    test('my Road cred is cached; other riders and club boards are not', () {
      for (final p in ['/me/road-cred', '/me/road-cred/history?before=x', '/me/challenges', '/me/place-reviews', '/crews/c1/road-cred']) {
        expect(OfflinePolicy.cacheableRead(p), isTrue, reason: p);
      }
      for (final p in ['/riders/meera/card', '/crews/c1/leaderboard?period=week', '/crews/c1/eligibility']) {
        expect(OfflinePolicy.cacheableRead(p), isFalse, reason: p);
      }
      // Unchanged: a crew page itself is still cached.
      expect(OfflinePolicy.cacheableRead('/crews/c1'), isTrue);
    });
  });
}
