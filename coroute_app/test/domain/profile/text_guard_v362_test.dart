// v3.62 negative-scenario fixes 12, 13, 31: the app pre-check (ProfileAbout + TextGuard) gives the same answer as the
// gateway for every case in gateway/test/fixtures/text_guard_cases_362.json (serverOnly cases are the gateway's
// abusive-word list, which the app does not carry: it shows the gateway's message), and the refusal messages read well.
import 'dart:convert';
import 'dart:io';

import 'package:coroute_app/domain/profile/profile_about_v362.dart';
import 'package:coroute_app/domain/profile/text_guard_v362.dart';
import 'package:coroute_app/domain/social/club_fields.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final cases = (jsonDecode(File('gateway/test/fixtures/text_guard_cases_362.json').readAsStringSync()) as Map)['cases'] as List;

  test('same rules as the gateway: the shared case table', () {
    expect(cases.length, greaterThanOrEqualTo(40));
    for (final (i, c) in cases.indexed) {
      final field = c['field'] as String, text = c['text'] as String;
      final want = c['serverOnly'] == true ? null : c['code'] as String?;
      final got = field == 'bio' ? ProfileAbout.bioCode(text) : ProfileAbout.cityCode(text);
      expect(got, want, reason: '$field #$i');
      final msg = field == 'bio' ? ProfileAbout.bioError(text) : ProfileAbout.cityError(text);
      expect(msg == null, want == null, reason: 'message for $field #$i');
    }
  });

  test('phone rule edges: amounts, years and dates pass; disguised numbers do not', () {
    for (final s in ['ridden 1,20,000 km', '10,00,000 kms in ten years', 'since 2015, 1,20,000 km', '2015 / 2019 / 2023', 'born 1/1/1990', 'three rides, two crews, one love', 'KA 05 MH 1234']) {
      expect(TextGuard.hasPhoneLike(s), isFalse, reason: s);
    }
    for (final s in ['98765 43210', '98765,43210', '①②③④⑤⑥⑦', 'सात आठ नौ एक दो तीन चार', 'nine🔥eight🔥seven🔥six🔥five🔥four🔥three', '98,76,543']) {
      expect(TextGuard.hasPhoneLike(s), isTrue, reason: s);
    }
    expect(TextGuard.hasPhoneLike('98,76,543 km'), isFalse);
  });

  test('friendly messages: city hint, too exact, handles', () {
    expect(ProfileAbout.cityHint, 'Town or city only');
    expect(ProfileAbout.cityError('500081'), ProfileAbout.cityTooExactMessage);
    expect(ProfileAbout.cityError('2nd Cross Indiranagar'), contains('Town or city only'));
    expect(ProfileAbout.bioError('insta: rider_raj'), contains('handles'));
    expect(ProfileAbout.bioError('nine eight seven six five four three'), contains('phone numbers'));
  });

  test('club refusals: TEXT_NOT_ALLOWED on a rule / ring text / name, CITY_TOO_EXACT', () {
    final rule = ClubFieldError.from(status: 422, code: 'TEXT_NOT_ALLOWED', reason: 'LANGUAGE', body: {'index': 1}, fallback: 'x');
    expect(rule.message, 'Rule 2: please change the wording.');
    expect(rule.index, 1);
    final ring = ClubFieldError.from(status: 422, code: 'TEXT_NOT_ALLOWED', reason: 'LANGUAGE', body: {'key': 'ringText'}, fallback: 'x');
    expect(ring.message, 'Ring text: please change the wording.');
    const server = 'Please choose a different name: some words are not allowed on CoRoute.';
    expect(ClubFieldError.from(status: 422, code: 'TEXT_NOT_ALLOWED', fallback: server).message, server);
    expect(ClubFieldError.from(status: 422, code: 'TEXT_NOT_ALLOWED', fallback: '').message, ProfileAbout.textNotAllowedMessage);
    expect(ClubFieldError.from(status: 422, code: 'CITY_TOO_EXACT', fallback: 'x').message, ProfileAbout.cityTooExactMessage);
  });
}
