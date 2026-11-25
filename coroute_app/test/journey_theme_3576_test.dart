import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/journey/journey_colors.dart';

/// v3.57.6 theme alignment: the journey screens and Replay take their colours from the app theme. These
/// checks read the real light and dark palettes from lib/core/theme/app_palette.dart (so they cannot drift)
/// and apply the same rules the screens use. Pure (runs with tool/pure_dart_test/run.sh).
Map<String, int> _tokens(String block) => {
      for (final m in RegExp(r'(\w+): Color\(0x([0-9A-Fa-f]{8})\)').allMatches(block)) m.group(1)!: int.parse(m.group(2)!, radix: 16),
    };

List<int> _members(String block) {
  final i = block.indexOf('members: [');
  final end = block.indexOf(']', i);
  return [for (final m in RegExp(r'Color\(0x([0-9A-Fa-f]{8})\)').allMatches(block.substring(i, end))) int.parse(m.group(1)!, radix: 16)];
}

void main() {
  final src = File('lib/core/theme/app_palette.dart').readAsStringSync();
  final lightAt = src.indexOf('static const AppPalette light');
  final darkAt = src.indexOf('static const AppPalette dark');
  final themes = {
    'light': src.substring(lightAt, darkAt),
    'dark': src.substring(darkAt),
  };

  for (final MapEntry(key: name, value: block) in themes.entries) {
    final t = _tokens(block);
    final page = t['background']!, card = t['surface']!, inner = t['surfaceAlt']!, text = t['text']!;
    final surfaces = [page, card, inner];

    group('$name theme', () {
      test('journey text and accents are readable (≥ 4.5:1) on the page, cards and inner cards', () {
        for (final k in ['text', 'textMuted']) {
          for (final b in [page, card]) {
            expect(JourneyColors.contrast(t[k]!, b), greaterThanOrEqualTo(4.5), reason: '$k on ${b.toRadixString(16)}');
          }
        }
        // JP.night / amber / teal / green / rose = readable(theme token).
        for (final k in ['info', 'accentStrong', 'primary', 'success', 'danger']) {
          final c = JourneyColors.readable(t[k]!, surfaces, text);
          for (final b in surfaces) {
            expect(JourneyColors.contrast(c, b), greaterThanOrEqualTo(4.5), reason: '$k on ${b.toRadixString(16)}');
          }
        }
      });

      test('primary buttons and tonal chips are readable', () {
        expect(JourneyColors.contrast(t['onPrimary']!, t['primary']!), greaterThanOrEqualTo(4.5));
        final goldText = JourneyColors.readable(t['accentStrong']!, surfaces, text);
        expect(JourneyColors.contrast(goldText, t['accentSoft']!), greaterThanOrEqualTo(4.0), reason: 'badge / pill text on accentSoft');
      });

      test('rider colours: shapes ≥ 3:1 on the page and cards, initials ≥ 4.5:1, all different', () {
        final members = _members(block);
        expect(members.length, greaterThanOrEqualTo(8));
        expect(members.toSet().length, members.length);
        for (final m in members) {
          for (final b in [page, card]) {
            expect(JourneyColors.contrast(m, b), greaterThanOrEqualTo(3.0), reason: '${m.toRadixString(16)} on ${b.toRadixString(16)}');
          }
          expect(JourneyColors.contrast(JourneyColors.inkOn(m), m), greaterThanOrEqualTo(4.5), reason: 'initial on ${m.toRadixString(16)}');
        }
      });

      test('route colours read over the map halo (≥ 3:1)', () {
        final halo = name == 'light' ? JourneyColors.haloLight : JourneyColors.haloDark;
        for (final r in [JourneyColors.routeNight, JourneyColors.routeDawn, JourneyColors.routeDay, JourneyColors.routeEvening]) {
          expect(JourneyColors.contrast(r, halo), greaterThanOrEqualTo(3.0), reason: r.toRadixString(16));
        }
      });
    });
  }

  test('readable() leaves passing colours alone and only nudges failing ones', () {
    expect(JourneyColors.readable(0xFF1F2328, [0xFFFFFFFF], 0xFF000000), 0xFF1F2328);
    final c = JourneyColors.readable(0xFF3E8E5E, [0xFFF6F4F0], 0xFF1F2328);
    expect(c, isNot(0xFF3E8E5E));
    expect(JourneyColors.contrast(c, 0xFFF6F4F0), greaterThanOrEqualTo(4.5));
    expect(JourneyColors.inkOn(0xFFFFD54F), 0xFF000000);
    expect(JourneyColors.inkOn(0xFF1565C0), 0xFFFFFFFF);
  });
}
