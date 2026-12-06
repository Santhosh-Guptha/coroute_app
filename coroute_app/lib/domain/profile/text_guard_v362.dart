// v3.62 negative-scenario fixes 12 and 13: the app copy of gateway/src/text_guard.js (phone numbers in any
// disguise, @handles and contact-platform ids, a city that is an address). Pure Dart, so Edit profile can say what is
// wrong before Save. The gateway is the judge; both are tested against gateway/test/fixtures/text_guard_cases_362.json.
// The abusive-word list stays on the gateway only (fix 31): the app shows the gateway's TEXT_NOT_ALLOWED message.
//
// PHONE RULE: a "run" is digits and digit words (English / Hindi / Telugu, Latin or script, double / triple, tens)
// joined only by spaces, . - _ ( ) + * / # ~ | or symbols / emoji (not ':', so "05:30-08:30" is a time); any other word ends it, and so does a comma
// followed by a space. A run of 7 or more digits is a phone number, except a comma-grouped amount ("1,20,000"; 7 to 9
// digits only before a unit word such as km), years only ("2015-2023") and a date ("12.05.2019").
library;

class TextGuard {
  TextGuard._();

  // Zero of each decimal-digit block mapped to ASCII (the same table as the gateway).
  static const List<int> _digitZeros = [0x0660, 0x06F0, 0x0966, 0x09E6, 0x0A66, 0x0AE6, 0x0B66, 0x0BE6, 0x0C66, 0x0CE6, 0x0D66, 0xFF10];

  /// Lower case, other-script digits as ASCII, keycap / variation marks removed, circled digits as digits.
  static String normaliseDigits(String s) {
    final b = StringBuffer();
    for (final cp in s.runes) {
      String? mapped;
      for (final z in _digitZeros) {
        if (cp >= z && cp <= z + 9) {
          mapped = '${cp - z}';
          break;
        }
      }
      if (mapped == null && cp >= 0x2460 && cp <= 0x2468) mapped = '${cp - 0x2460 + 1}';
      if (mapped == null && cp == 0x24EA) mapped = '0';
      if (mapped == null && (cp == 0xFE0F || cp == 0x20E3)) mapped = '';
      b.write(mapped ?? String.fromCharCode(cp));
    }
    return b.toString().toLowerCase();
  }

  static const Map<String, int> _digitWords = {
    // English
    'zero': 1, 'one': 1, 'two': 1, 'three': 1, 'four': 1, 'five': 1, 'six': 1, 'seven': 1, 'eight': 1, 'nine': 1,
    'double': 1, 'triple': 2,
    'ten': 2, 'twenty': 2, 'thirty': 2, 'forty': 2, 'fifty': 2, 'sixty': 2, 'seventy': 2, 'eighty': 2, 'ninety': 2,
    // Hindi (Latin)
    'shunya': 1, 'shoonya': 1, 'sunya': 1, 'ek': 1, 'do': 1, 'teen': 1, 'tin': 1, 'char': 1, 'chaar': 1,
    'panch': 1, 'paanch': 1, 'chhe': 1, 'chhah': 1, 'che': 1, 'cheh': 1, 'saat': 1, 'sat': 1,
    'aath': 1, 'ath': 1, 'aat': 1, 'nau': 1, 'nav': 1,
    // Telugu (Latin)
    'sunna': 1, 'soonya': 1, 'okati': 1, 'okkati': 1, 'rendu': 1, 'moodu': 1, 'mudu': 1, 'naalugu': 1, 'nalugu': 1,
    'aidu': 1, 'ayidu': 1, 'aaru': 1, 'aru': 1, 'edu': 1, 'eedu': 1, 'enimidi': 1, 'enimidhi': 1, 'tommidi': 1, 'thommidi': 1,
    // Hindi (Devanagari)
    'शून्य': 1, 'एक': 1, 'दो': 1, 'तीन': 1, 'चार': 1, 'पांच': 1, 'पाँच': 1, 'छह': 1, 'छः': 1, 'छे': 1, 'सात': 1, 'आठ': 1, 'नौ': 1,
    // Telugu (script)
    'సున్నా': 1, 'సున్న': 1, 'ఒకటి': 1, 'రెండు': 1, 'మూడు': 1, 'నాలుగు': 1, 'ఐదు': 1, 'ఆరు': 1, 'ఏడు': 1, 'ఎనిమిది': 1, 'తొమ్మిది': 1,
  };

  static const Set<String> _unitWords = {
    'km', 'kms', 'kilometre', 'kilometres', 'kilometer', 'kilometers', 'mile', 'miles', 'mi', 'k', 'ride', 'rides', 'rider',
    'riders', 'member', 'members', 'ft', 'feet', 'm', 'metre', 'metres', 'meter', 'meters', 'hrs', 'hours', 'days', 'trips', 'kmph',
  };

  static const String _placeholder = '\uE000';
  static final RegExp _commaGrouped = RegExp(r'(?<![\d,])\d{1,3}(?:,\d{2,3})+(?![\d,])');
  static final RegExp _indianGrouping = RegExp(r'^\d{1,2}(?:,\d{2})*,\d{3}$');
  static final RegExp _westernGrouping = RegExp(r'^\d{1,3}(?:,\d{3})+$');
  static final RegExp _token = RegExp(r'(\d+)|([\p{L}\p{M}]+)|(\s+)|(.)', unicode: true, dotAll: true);
  static final RegExp _glue = RegExp(r'^[.\-‐-―_()+*/#~|•·]$', unicode: true);
  static final RegExp _symbol = RegExp(r'^[\p{S}]$', unicode: true);
  static final RegExp _leadingWord = RegExp(r'^\s*(\p{L}+)', unicode: true);

  static String _dropAmounts(String s) => s.replaceAllMapped(_commaGrouped, (m) {
        final g = m.group(0)!;
        if (!_indianGrouping.hasMatch(g) && !_westernGrouping.hasMatch(g)) return g;
        final digits = g.replaceAll(',', '').length;
        if (digits <= 6) return _placeholder;
        if (digits > 9) return g;
        final next = _leadingWord.firstMatch(s.substring(m.end))?.group(1);
        return next != null && _unitWords.contains(next) ? _placeholder : g;
      });

  static List<_Run> _runsOf(String s) {
    final text = _dropAmounts(normaliseDigits(s));
    final tokens = _token.allMatches(text).toList();
    final runs = <_Run>[];
    _Run? cur;
    void end() {
      if (cur != null && cur!.digits > 0) runs.add(cur!);
      cur = null;
    }

    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i];
      final num = t.group(1), word = t.group(2), space = t.group(3), other = t.group(4);
      if (num != null) {
        cur ??= _Run();
        cur!.digits += num.length;
        cur!.groups.add(num);
      } else if (word != null) {
        final n = _digitWords[word];
        if (n == null) {
          end();
          continue;
        }
        cur ??= _Run();
        cur!.digits += n;
        cur!.words += 1;
      } else if (space != null) {
        // glue
      } else if (other == ',') {
        // "98765,43210" glues; "350, 650" and "2015, 1990" end the run.
        final prev = i > 0 ? tokens[i - 1].group(1) : null;
        final next = i + 1 < tokens.length ? tokens[i + 1].group(1) : null;
        if (prev == null || next == null) end();
      } else if (other != null && (_glue.hasMatch(other) || _symbol.hasMatch(other))) {
        // glue
      } else {
        end();
      }
    }
    end();
    return runs;
  }

  static bool _isYear(String g) => RegExp(r'^(19|20)\d\d$').hasMatch(g);

  static bool _isDate(_Run r) {
    if (r.words > 0 || r.groups.length != 3) return false;
    final a = r.groups[0], b = r.groups[1], c = r.groups[2];
    if (a.length > 2 || b.length > 2 || !(c.length == 2 || c.length == 4)) return false;
    final x = int.parse(a), y = int.parse(b);
    bool dm(int d, int mo) => d >= 1 && d <= 31 && mo >= 1 && mo <= 12;
    return dm(x, y) || dm(y, x);
  }

  /// True when [s] has a phone number in any disguise (see PHONE RULE).
  static bool hasPhoneLike(String s) => _runsOf(s).any((r) {
        if (r.digits < 7) return false;
        if (r.words == 0 && r.groups.every(_isYear)) return false;
        if (_isDate(r)) return false;
        return true;
      });

  // ------------------------------------------------------------------ handles and contact platforms
  static final RegExp _handle = RegExp(r'(^|[^\p{L}\p{N}_.@])@[\p{L}\p{N}_.]{2,}', unicode: true);
  static const Set<String> _platforms = {
    'insta', 'instagram', 'ig', 'whatsapp', 'whatsap', 'watsapp', 'watsap', 'telegram', 'snap', 'snapchat', 'fb',
    'facebook', 'youtube', 'yt', 'twitter', 'threads', 'discord', 'signal', 'linkedin', 'sharechat', 'moj',
  };
  static const Set<String> _idWords = {'id', 'handle', 'username', 'user', 'acc', 'account', 'no', 'number', 'num'};
  static final RegExp _idSep = RegExp(r'^[:=>\-–—]+$');
  static final RegExp _contactMe = RegExp(r'(^|[^\p{L}])(dm|pm|inbox|whatsapp|telegram|ping)\s+me\b', unicode: true);
  static final RegExp _platformToken = RegExp(r'^[^\p{L}]*(\p{L}+)(.*)$', unicode: true);
  static final RegExp _nonLetters = RegExp(r'[^\p{L}]', unicode: true);

  static bool _idLike(String t) =>
      RegExp(r'\p{L}', unicode: true).hasMatch(t) && RegExp(r'[_.\d]').hasMatch(t) && t.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').length >= 3;

  /// @handles, `<platform>: <id>`, `<platform> rider_raj`, "dm me".
  static bool hasContactHandle(String s) {
    final text = normaliseDigits(s);
    if (_handle.hasMatch(text) || _contactMe.hasMatch(text)) return true;
    final toks = text.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    for (var i = 0; i < toks.length; i++) {
      final mm = _platformToken.firstMatch(toks[i]);
      if (mm == null || !_platforms.contains(mm.group(1))) continue;
      final rest = mm.group(2) ?? '';
      // Glued id ("insta:rider_raj", "ig-raj99").
      if (RegExp(r'^[:=>\-–—]+[\p{L}\p{N}]', unicode: true).hasMatch(rest)) return true;
      var explicit = RegExp(r'[:=>\-–—]').hasMatch(rest);
      var j = i + 1;
      // Skip "id", "handle", ":", "-", "is", "at", "on": an id word or a separator makes the next token an id.
      while (j < toks.length) {
        final w = toks[j].replaceAll(_nonLetters, '');
        if (_idSep.hasMatch(toks[j]) || _idWords.contains(w)) {
          explicit = true;
        } else if (!const ['is', 'at', 'on'].contains(w) || RegExp(r'[\p{N}_.]', unicode: true).hasMatch(toks[j])) {
          break;
        }
        if (RegExp(r'[:=]$').hasMatch(toks[j])) explicit = true;
        j++;
      }
      if (j >= toks.length) continue;
      final next = toks[j];
      if (_idLike(next)) return true;
      if (explicit && RegExp(r'[\p{L}\p{N}]{3,}', unicode: true).hasMatch(next)) return true;
    }
    return false;
  }

  // ------------------------------------------------------------------ city
  static const Set<String> _addressWords = {
    'street', 'st', 'road', 'rd', 'lane', 'ln', 'cross', 'main', 'sector', 'sec', 'flat', 'flats', 'apartment', 'apartments',
    'apt', 'block', 'blk', 'plot', 'house', 'hno', 'door', 'floor', 'phase', 'stage', 'tower', 'wing', 'gali', 'marg', 'galli',
  };
  static const Set<String> _numberHints = {
    'no', 'number', 'num', 'first', 'second', 'third', 'fourth', 'fifth', 'sixth', 'seventh', 'eighth', 'ninth', 'tenth',
    'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen',
    'i', 'ii', 'iii', 'iv', 'v', 'vi', 'vii', 'viii', 'ix', 'x', 'xi', 'xii', 'a', 'b', 'c', 'd',
  };

  /// A profile city that is an address: any digit (pin, house or plot number) or an address word next to a number.
  static bool cityTooExact(String s) {
    final text = normaliseDigits(s);
    if (RegExp(r'\d').hasMatch(text) || text.contains('#')) return true;
    final words = text.split(RegExp(r'[^\p{L}\p{M}]+', unicode: true)).where((w) => w.isNotEmpty).toList();
    bool numberish(int i) => i >= 0 && i < words.length && (_numberHints.contains(words[i]) || _digitWords.containsKey(words[i]));
    for (var i = 0; i < words.length; i++) {
      if (!_addressWords.contains(words[i])) continue;
      if (numberish(i - 1) || numberish(i + 1)) return true;
    }
    return RegExp(r'(^|[^\p{L}])(h|d)\s*\.?\s*no\b', unicode: true).hasMatch(text);
  }
}

class _Run {
  int digits = 0;
  int words = 0;
  final List<String> groups = [];
}
