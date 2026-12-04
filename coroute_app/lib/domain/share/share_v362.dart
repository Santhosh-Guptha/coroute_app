// v3.62 wave 4 share cards (design canvas "CoRoute v3.62 Redesign", boards Share_*): the pure rules of the card
// studio. Pure Dart, tested without a device.
//
// Rules kept on every card (Share_Templates footer, Share_SizeExport):
//  * the start and end of a route are trimmed 500 m and private places are cut out (TripCardPrivacy), always: the
//    "Hide exact start location" switch is on for every card and is never saved off in a style;
//  * the meet-up point is the host's place name, never a position from GPS; never a home;
//  * no speed figure on any card (no stat, no sticker, no caption idea; the editor says "Top speed: Never shared");
//  * no phone numbers, links or @handles in the rider's own words (title, caption);
//  * clock time is off unless the rider turns it on;
//  * the CoRoute mark may be hidden but is never stretched or recoloured.
// Templates locked by level or points are locked only while `roadCred` is on; with it off, all are open.

/// The four template boards.
enum StudioGroup {
  ride('Ride recap'),
  fun('Bold and fun'),
  club('Club'),
  invite('Ride invite');

  const StudioGroup(this.label);
  final String label;
}

/// What the card is about (sets which groups the template picker offers).
enum StudioSource { rideRecap, rideInvite, clubInvite }

/// Every template of Share_Templates, Share_FunTemplates, Share_ClubTemplates and Share_InviteTemplates.
enum StudioTemplate {
  // Share_Templates (v3.62 templates v2, board Share_Templates_v2: the route card leads the ride set)
  routeCard(StudioGroup.ride, 'Route card', 'Route line, big distance, time and date'),
  classicPhoto(StudioGroup.ride, 'Classic photo', 'Photo full bleed, title and 3 stats', photo: true),
  mapOnly(StudioGroup.ride, 'Map only', 'Route on a soft map, start area hidden'),
  statsStrip(StudioGroup.ride, 'Stats strip', 'Photo on top, 4 stats in a band', photo: true),
  routePoster(StudioGroup.ride, 'Route poster', 'Big type, route line, bold colour', minLevel: 4),
  minimal(StudioGroup.ride, 'Minimal', 'One number, lots of space'),
  polaroid(StudioGroup.ride, 'Polaroid', 'Framed photo with a handwritten feel', photo: true),
  groupPhoto(StudioGroup.ride, 'Group photo', 'Up to 4 photos, initials and the club stamp', photo: true, forGroup: true),
  nightRide(StudioGroup.ride, 'Night ride', 'Dark sky, glowing route line', minPoints: 500),
  // Share_FunTemplates
  boardingPass(StudioGroup.fun, 'Boarding pass', 'From and to codes, wheels up time'),
  filmStrip(StudioGroup.fun, 'Film strip', 'Three photos like a reel', photo: true),
  odometer(StudioGroup.fun, 'Odometer', 'Rolling digits and a ride dial'),
  roadSign(StudioGroup.fun, 'Road sign', 'Warning sign plus a milestone board'),
  stickerBomb(StudioGroup.fun, 'Sticker bomb', 'Photo covered in ride stickers', photo: true, minLevel: 4),
  clubStampPoster(StudioGroup.fun, 'Club stamp poster', 'The club stamp is the hero', forGroup: true),
  // Share_ClubTemplates
  coverHero(StudioGroup.club, 'Cover hero', 'Club cover photo, big name, code'),
  rulesTeaser(StudioGroup.club, 'Rules teaser', 'Top 4 club rules, picked by admin'),
  qrJoin(StudioGroup.club, 'QR join card', 'Big QR and code; print it for meets'),
  nextRidePoster(StudioGroup.club, 'Next ride poster', 'Date, wheels up, route, seats'),
  welcomeMembers(StudioGroup.club, 'Welcome new members', 'First names and initials only'),
  monthlyRecap(StudioGroup.club, 'Monthly club recap', 'Club totals, no rider ranking'),
  // Share_InviteTemplates
  dateBadge(StudioGroup.invite, 'Date badge', 'Calendar tile and one clear ask'),
  routeMapInvite(StudioGroup.invite, 'Route map invite', 'Route and stops; start area fuzzed'),
  joinWithCode(StudioGroup.invite, 'Join with code', 'The code is the hero, easy to read out'),
  countdown(StudioGroup.invite, 'Countdown', 'Time left, counted when you share'),
  meetupPoint(StudioGroup.invite, 'Meet-up point card', 'A public spot, time and what to bring'),
  clubRideInvite(StudioGroup.invite, 'Club ride invite', 'Club stamp front and centre', forGroup: true);

  const StudioTemplate(this.group, this.label, this.sub, {this.photo = false, this.forGroup = false, this.minLevel = 0, this.minPoints = 0});

  final StudioGroup group;
  final String label;
  final String sub;

  /// Takes the rider's photo (the Photo tab's sliders show).
  final bool photo;

  /// Made for a club or crew ride (the club stamp is part of it).
  final bool forGroup;

  /// Rider level needed while `roadCred` is on (0 = none). Level 4 is Road captain.
  final int minLevel;

  /// Road points needed while `roadCred` is on (0 = none).
  final int minPoints;

  static List<StudioTemplate> of(StudioGroup g) => [for (final t in values) if (t.group == g) t];

  /// The groups offered for a card source.
  static List<StudioGroup> groupsFor(StudioSource s) => switch (s) {
        StudioSource.rideRecap => const [StudioGroup.ride, StudioGroup.fun],
        StudioSource.rideInvite => const [StudioGroup.invite],
        StudioSource.clubInvite => const [StudioGroup.club],
      };

  static StudioTemplate firstFor(StudioSource s) => switch (s) {
        // v3.62 templates v2: a new recap opens on the route card; it looks finished without a photo.
        StudioSource.rideRecap => StudioTemplate.routeCard,
        StudioSource.rideInvite => StudioTemplate.dateBadge,
        StudioSource.clubInvite => StudioTemplate.coverHero,
      };
}

/// The rider's standing, for locks (from the gateway's road-cred summary).
class StudioStanding {
  const StudioStanding({required this.levelN, required this.points});
  final int levelN;
  final int points;
}

class StudioLocks {
  StudioLocks._();

  /// The rider level names the boards use for a lock line (gateway/src/road_cred.js RIDER_LEVELS).
  static String levelName(int n) => switch (n) {
        1 => 'New rider',
        2 => 'Weekend rider',
        3 => 'Pack rider',
        4 => 'Road captain',
        5 => 'Long hauler',
        6 => 'Legend of the road',
        _ => 'Level $n',
      };

  /// Null when [t] is open; else the board's lock line ("Unlock at Road captain"). With `roadCred` off ([credOn]
  /// false) every template is open. While road cred is on but not loaded ([standing] null), locked ones stay locked.
  static String? lockLine(StudioTemplate t, {required bool credOn, StudioStanding? standing}) {
    if (!credOn) return null;
    if (t.minLevel > 0 && (standing == null || standing.levelN < t.minLevel)) return 'Unlock at ${levelName(t.minLevel)}';
    if (t.minPoints > 0 && (standing == null || standing.points < t.minPoints)) return 'Unlocks at ${t.minPoints} RP';
    return null;
  }

  static bool locked(StudioTemplate t, {required bool credOn, StudioStanding? standing}) => lockLine(t, credOn: credOn, standing: standing) != null;
}

/// Share_SizeExport sizes. Every template fits every size.
enum StudioSize {
  story('Story', '9:16', 1080, 1920),
  post('Post', '1:1', 1080, 1080),
  portrait('Portrait', '4:5', 1080, 1350),
  landscape('Landscape', '16:9', 1920, 1080),
  status('WhatsApp status', '9:16', 1080, 1920);

  const StudioSize(this.label, this.ratio, this.widthPx, this.heightPx);
  final String label;
  final String ratio;
  final int widthPx;
  final int heightPx;
  double get aspect => widthPx / heightPx;
  bool get tall => heightPx > widthPx;
  bool get wide => widthPx > heightPx;
}

/// Share_StatsColours stats. Speed is never one of them. Climb is not a pickable stat: the route card shows it on its own
/// whenever the ride recorded it (StudioFacts.climbM).
enum StudioStat {
  distance('Distance', 'Tarmac eaten'),
  rideTime('Ride time', 'In the saddle'),
  stops('Stops', 'Chai stops'),
  riders('Riders', 'In the pack'),
  places('Places visited', 'Places visited');

  const StudioStat(this.label, this.riderWord);
  final String label;
  final String riderWord;

  static const int max = 4;
}

enum StudioFont { bold, classic, rounded, condensed }

enum TitlePosition { top, middle, bottom, overPhoto }

enum StudioAlign { left, centre, right }

/// Share_StatsColours card colours. "Club colour" comes from the club's look (accent and ink).
enum CardColour {
  teal('CoRoute teal'),
  amber('Amber'),
  night('Night'),
  white('White'),
  black('Black'),
  club('Club colour');

  const CardColour(this.label);
  final String label;
}

enum TextTone { auto, light, dark }

enum PhotoFilter { none, warm, mono, vivid, fade, dusk }

enum StampCorner {
  topLeft('Top left'),
  topRight('Top right'),
  centre('Centre'),
  bottomLeft('Bottom left'),
  bottomRight('Bottom right');

  const StampCorner(this.label);
  final String label;
}

/// The ride facts a card is drawn from. Built from the ride summary (recap), the trip (invite) or the club.
/// Never a position: the route arrives already trimmed, the meet-up is a place name.
class StudioFacts {
  const StudioFacts({
    this.title = '',
    this.from = '',
    this.to = '',
    this.date,
    this.distanceKm = 0,
    this.rideMinutes = 0,
    this.stops = 0,
    this.riders = 0,
    this.places = 0,
    this.climbM = 0,
    this.clubName = '',
    this.code = '',
    this.link = '',
    this.meetAt = '',
    this.going = 0,
    this.riderLimit = 0,
    this.city = '',
    this.members = 0,
    this.rules = const [],
    this.newMembers = const [],
    this.nightRide = false,
  });

  final String title;

  /// Town names only.
  final String from;
  final String to;
  final DateTime? date;
  final double distanceKm;
  final int rideMinutes;
  final int stops;
  final int riders;
  final int places;

  /// v3.62 templates v2: metres climbed on the ride; 0 = not known (the card then leaves it off). Filled from the ride
  /// report (RideShareData.climbM: the track's GPS heights, lib/domain/ride/elevation_gain.dart).
  final double climbM;
  final String clubName;
  final String code;
  final String link;

  /// The host's meet-up place name (never coordinates).
  final String meetAt;
  final int going;
  final int riderLimit;
  final String city;
  final int members;

  /// Club house rules (the first 4 show).
  final List<String> rules;

  /// First names of members who joined this month.
  final List<String> newMembers;
  final bool nightRide;

  bool get hasClub => clubName.trim().isNotEmpty;
  bool get hasCode => code.trim().isNotEmpty;
  bool get hasRoute => from.trim().isNotEmpty || to.trim().isNotEmpty;

  String get routeLine => [from.trim(), to.trim()].where((s) => s.isNotEmpty).join(' → ');

  String get distanceText => distanceKm <= 0 ? '' : (distanceKm >= 100 ? '${distanceKm.round()} km' : '${distanceKm.toStringAsFixed(distanceKm >= 10 ? 0 : 1)} km');

  /// "640 m climb", or '' when not known.
  String get climbText => climbM < 1 ? '' : '${climbM.round()} m';

  String get rideTimeText {
    if (rideMinutes <= 0) return '';
    final h = rideMinutes ~/ 60, m = rideMinutes % 60;
    return h == 0 ? '$m min' : '$h h ${m.toString().padLeft(2, '0')}';
  }

  /// A stat's value, or '' when this ride has no such fact (the stat is then left off the card).
  String statValue(StudioStat s) => switch (s) {
        StudioStat.distance => distanceText,
        StudioStat.rideTime => rideTimeText,
        StudioStat.stops => stops > 0 ? '$stops' : '',
        StudioStat.riders => riders > 0 ? '$riders' : '',
        StudioStat.places => places > 0 ? '$places' : '',
      };
}

/// Ride stickers (Share_ClubStamp sticker tab). A sticker with a number shows only when this ride backs it.
enum StudioSticker {
  chaiStops('Chai stops'),
  twistiesAhead('Twisties ahead'),
  km100('100 km club'),
  packOf('Pack of');

  const StudioSticker(this.label);
  final String label;

  /// The sticker text for this ride, or null when the ride does not back it.
  String? textFor(StudioFacts f) => switch (this) {
        StudioSticker.chaiStops => f.stops > 0 ? 'Chai stops: ${f.stops}' : null,
        StudioSticker.twistiesAhead => 'Twisties ahead',
        StudioSticker.km100 => f.distanceKm >= 100 ? '100 km club' : null,
        StudioSticker.packOf => f.riders >= 2 ? 'Pack of ${f.riders}' : null,
      };

  static List<StudioSticker> availableFor(StudioFacts f) => [for (final s in values) if (s.textFor(f) != null) s];
}

/// Text rules for the rider's own words.
class StudioText {
  StudioText._();

  static const int titleMax = 40;
  static const int captionMax = 80;

  static final RegExp _phone = RegExp(r'\+?\d[\d\s-]{7,}\d');
  static final RegExp _link = RegExp(r'(https?://|www\.|@[a-z0-9_.-]{2,})', caseSensitive: false);

  /// Why [text] cannot go on a card, or null.
  static String? problem(String text) {
    if (_phone.hasMatch(text)) return "Cards can't have phone numbers.";
    if (_link.hasMatch(text)) return "Cards can't have links or @handles. The join link goes on by itself.";
    return null;
  }

  /// One line, trimmed to [max]; phone numbers removed (never printed on a card).
  static String clean(String text, int max) {
    var t = text.replaceAll(RegExp(r'[\r\n\t]+'), ' ').replaceAll(_phone, '').replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    if (t.length > max) t = t.substring(0, max).trimRight();
    return t;
  }

  /// No speed words on a card: the board's rule "No speed figures".
  static final RegExp speedWords = RegExp(r'(km/h|kmph|kph|mph|top speed|avg speed|speed)', caseSensitive: false);

  static bool mentionsSpeed(String text) => speedWords.hasMatch(text);

  /// Title ideas for the shuffle button (Share_TextTools); none with a speed or a number the ride does not back.
  static List<String> titleIdeas(StudioFacts f) => [
        'Miles conquered',
        'Hills over everything',
        'Ghat road, take 3',
        if (f.riders >= 2) 'Pack of ${f.riders} rolled out',
        'Sunday, well spent',
        'Owls on wheels',
      ];

  /// Caption ideas (Share_TextTools); numbers come from this ride only.
  static List<String> captionIdeas(StudioFacts f, {bool clockTime = false}) => [
        if (f.stops > 0) 'Chai stops: ${f.stops}. Regrets: 0.',
        'Born to ride, forced to work Mondays',
        if (f.riders >= 2) 'Pack of ${f.riders} rolled out',
        'Twisties for breakfast',
        if (f.riders >= 2) 'Sweeper brought everyone home',
        'Sunday, well spent',
      ];
}

/// Everything the editor tabs change. Immutable.
class StudioConfig {
  const StudioConfig({
    this.template = StudioTemplate.classicPhoto,
    this.size = StudioSize.post,
    this.title = 'Miles conquered',
    this.caption = '',
    this.titlePosition = TitlePosition.top,
    this.font = StudioFont.bold,
    this.textSize = 4,
    this.align = StudioAlign.left,
    this.showDate = true,
    this.showPlace = true,
    this.showRiders = true,
    this.showClub = true,
    this.clockTime = false,
    this.stats = const [StudioStat.distance, StudioStat.rideTime, StudioStat.stops],
    this.riderWords = true,
    this.colour = CardColour.teal,
    this.tone = TextTone.auto,
    this.blur = 0,
    this.shade = 60,
    this.photoPath,
    this.photoZoom = 1,
    this.photoX = 0,
    this.photoY = 0,
    this.fill = true,
    this.quarterTurns = 0,
    this.flip = false,
    this.filter = PhotoFilter.none,
    this.brightness = 0,
    this.contrast = 0,
    this.photoBehindText = 80,
    this.stickers = const [],
    this.stampOn = false,
    this.stampCorner = StampCorner.bottomRight,
    // v3.62 templates v2: 18 % (was 22 %) so the stamp sits beside the stats instead of covering them.
    this.stampSize = 18,
    this.stampTilt = -14,
    this.showMark = true,
    this.addJoinLink = false,
  });

  final StudioTemplate template;
  final StudioSize size;
  final String title;
  final String caption;
  final TitlePosition titlePosition;
  final StudioFont font;

  /// 1..7 (the Text tab's Size slider).
  final int textSize;
  final StudioAlign align;
  final bool showDate;
  final bool showPlace;
  final bool showRiders;
  final bool showClub;

  /// Off by default (board: "Clock time (off by default)").
  final bool clockTime;
  final List<StudioStat> stats;
  final bool riderWords;
  final CardColour colour;
  final TextTone tone;

  /// 0..20.
  final double blur;

  /// 0..100 (%).
  final double shade;
  final String? photoPath;

  /// 1..4.
  final double photoZoom;

  /// -1..1.
  final double photoX;
  final double photoY;
  final bool fill;
  final int quarterTurns;
  final bool flip;
  final PhotoFilter filter;

  /// -50..50.
  final double brightness;
  final double contrast;

  /// 0..100 (%).
  final double photoBehindText;
  final List<StudioSticker> stickers;
  final bool stampOn;
  final StampCorner stampCorner;

  /// 10..40 (% of the card width).
  final double stampSize;

  /// -30..30 degrees.
  final double stampTilt;
  final bool showMark;
  final bool addJoinLink;

  /// Always on: trims 500 m at both ends and the rider's private places. Not a setting.
  bool get hideStart => true;

  static StudioConfig startFor(StudioSource s, StudioFacts f) => StudioConfig(
        template: StudioTemplate.firstFor(s),
        title: StudioText.clean(f.title.isEmpty ? 'Miles conquered' : (s == StudioSource.rideRecap ? 'Miles conquered' : f.title), StudioText.titleMax),
        stampOn: f.hasClub,
        addJoinLink: s != StudioSource.rideRecap && f.hasCode,
        size: s == StudioSource.rideRecap ? StudioSize.post : StudioSize.story,
      );

  double _clampD(double v, double lo, double hi, double fb) => v.isFinite ? v.clamp(lo, hi).toDouble() : fb;

  StudioConfig copyWith({
    StudioTemplate? template,
    StudioSize? size,
    String? title,
    String? caption,
    TitlePosition? titlePosition,
    StudioFont? font,
    int? textSize,
    StudioAlign? align,
    bool? showDate,
    bool? showPlace,
    bool? showRiders,
    bool? showClub,
    bool? clockTime,
    List<StudioStat>? stats,
    bool? riderWords,
    CardColour? colour,
    TextTone? tone,
    double? blur,
    double? shade,
    Object? photoPath = _keep,
    double? photoZoom,
    double? photoX,
    double? photoY,
    bool? fill,
    int? quarterTurns,
    bool? flip,
    PhotoFilter? filter,
    double? brightness,
    double? contrast,
    double? photoBehindText,
    List<StudioSticker>? stickers,
    bool? stampOn,
    StampCorner? stampCorner,
    double? stampSize,
    double? stampTilt,
    bool? showMark,
    bool? addJoinLink,
  }) {
    final nextPhoto = identical(photoPath, _keep) ? this.photoPath : photoPath as String?;
    final newPhoto = nextPhoto != this.photoPath;
    return StudioConfig(
      template: template ?? this.template,
      size: size ?? this.size,
      title: title == null ? this.title : StudioText.clean(title, StudioText.titleMax),
      caption: caption == null ? this.caption : StudioText.clean(caption, StudioText.captionMax),
      titlePosition: titlePosition ?? this.titlePosition,
      font: font ?? this.font,
      textSize: (textSize ?? this.textSize).clamp(1, 7),
      align: align ?? this.align,
      showDate: showDate ?? this.showDate,
      showPlace: showPlace ?? this.showPlace,
      showRiders: showRiders ?? this.showRiders,
      showClub: showClub ?? this.showClub,
      clockTime: clockTime ?? this.clockTime,
      stats: stats == null ? this.stats : List.unmodifiable(stats.toSet().take(StudioStat.max)),
      riderWords: riderWords ?? this.riderWords,
      colour: colour ?? this.colour,
      tone: tone ?? this.tone,
      blur: _clampD(blur ?? this.blur, 0, 20, 0),
      shade: _clampD(shade ?? this.shade, 0, 100, 60),
      photoPath: nextPhoto,
      photoZoom: newPhoto ? 1 : _clampD(photoZoom ?? this.photoZoom, 1, 4, 1),
      photoX: newPhoto ? 0 : _clampD(photoX ?? this.photoX, -1, 1, 0),
      photoY: newPhoto ? 0 : _clampD(photoY ?? this.photoY, -1, 1, 0),
      fill: fill ?? this.fill,
      quarterTurns: (quarterTurns ?? this.quarterTurns) % 4,
      flip: flip ?? this.flip,
      filter: filter ?? this.filter,
      brightness: _clampD(brightness ?? this.brightness, -50, 50, 0),
      contrast: _clampD(contrast ?? this.contrast, -50, 50, 0),
      photoBehindText: _clampD(photoBehindText ?? this.photoBehindText, 0, 100, 80),
      stickers: stickers == null ? this.stickers : List.unmodifiable(stickers.toSet()),
      stampOn: stampOn ?? this.stampOn,
      stampCorner: stampCorner ?? this.stampCorner,
      stampSize: _clampD(stampSize ?? this.stampSize, 10, 40, 18),
      stampTilt: _clampD(stampTilt ?? this.stampTilt, -30, 30, -14),
      showMark: showMark ?? this.showMark,
      addJoinLink: addJoinLink ?? this.addJoinLink,
    );
  }

  /// Turns [s] on or off. Refuses a fifth stat (board: "4 is the limit. Turn one off to add another.") and the last
  /// one off (a card keeps at least one stat).
  StudioConfig toggleStat(StudioStat s) {
    final next = List<StudioStat>.from(stats);
    if (next.contains(s)) {
      if (next.length <= 1) return this;
      next.remove(s);
    } else {
      if (next.length >= StudioStat.max) return this;
      next.add(s);
    }
    return copyWith(stats: next);
  }

  StudioConfig toggleSticker(StudioSticker s) {
    final next = List<StudioSticker>.from(stickers);
    next.contains(s) ? next.remove(s) : next.add(s);
    return copyWith(stickers: next);
  }

  /// Keeps the photo, words and stats, takes the look of [style] (board: "Your photo, words and stats stay when you
  /// switch template"; a saved style holds no photo and no words).
  StudioConfig withStyle(StudioStyle style) => copyWith(
        template: style.template,
        font: style.font,
        colour: style.colour,
        tone: style.tone,
        filter: style.filter,
        stickers: style.stickers,
        showMark: style.showMark,
        textSize: style.textSize,
        align: style.align,
        titlePosition: style.titlePosition,
      );
}

const Object _keep = Object();

/// A saved card style (Share_SavedStyles): "Saves template, filter, fonts, colours, stats and stickers. Not your
/// photo or words." Hide exact start location is never part of it (always on).
class StudioStyle {
  const StudioStyle({
    required this.name,
    required this.template,
    this.font = StudioFont.bold,
    this.colour = CardColour.teal,
    this.tone = TextTone.auto,
    this.filter = PhotoFilter.none,
    this.stickers = const [],
    this.showMark = true,
    this.textSize = 4,
    this.align = StudioAlign.left,
    this.titlePosition = TitlePosition.top,
  });

  static const int nameMax = 24;
  static const int maxStyles = 12;

  final String name;
  final StudioTemplate template;
  final StudioFont font;
  final CardColour colour;
  final TextTone tone;
  final PhotoFilter filter;
  final List<StudioSticker> stickers;
  final bool showMark;
  final int textSize;
  final StudioAlign align;
  final TitlePosition titlePosition;

  static StudioStyle from(String name, StudioConfig c) => StudioStyle(
        name: StudioText.clean(name, nameMax).isEmpty ? 'My style' : StudioText.clean(name, nameMax),
        template: c.template,
        font: c.font,
        colour: c.colour,
        tone: c.tone,
        filter: c.filter,
        stickers: c.stickers,
        showMark: c.showMark,
        textSize: c.textSize,
        align: c.align,
        titlePosition: c.titlePosition,
      );

  /// "Classic photo · Warm · Bold".
  String get summary => [template.label, if (filter != PhotoFilter.none) _cap(filter.name), _cap(font.name), if (!showMark) 'mark hidden', if (stickers.isNotEmpty) '${stickers.length} ${stickers.length == 1 ? 'sticker' : 'stickers'}'].join(' · ');

  static String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  Map<String, Object> toJson() => {
        'name': name,
        'template': template.name,
        'font': font.name,
        'colour': colour.name,
        'tone': tone.name,
        'filter': filter.name,
        'stickers': [for (final s in stickers) s.name],
        'showMark': showMark,
        'textSize': textSize,
        'align': align.name,
        'titlePosition': titlePosition.name,
      };

  static T _enum<T extends Enum>(List<T> values, Object? v, T fb) {
    for (final x in values) {
      if (x.name == v) return x;
    }
    return fb;
  }

  /// Null for anything broken. Unknown keys (photo, words, hideStart) are ignored by design.
  static StudioStyle? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = j['name'];
    if (name is! String || name.trim().isEmpty) return null;
    final t = _enum(StudioTemplate.values, j['template'], StudioTemplate.classicPhoto);
    return StudioStyle(
      name: StudioText.clean(name, nameMax),
      template: t,
      font: _enum(StudioFont.values, j['font'], StudioFont.bold),
      colour: _enum(CardColour.values, j['colour'], CardColour.teal),
      tone: _enum(TextTone.values, j['tone'], TextTone.auto),
      filter: _enum(PhotoFilter.values, j['filter'], PhotoFilter.none),
      stickers: [
        if (j['stickers'] is List)
          for (final s in j['stickers'] as List)
            for (final v in StudioSticker.values)
              if (v.name == s) v,
      ],
      showMark: j['showMark'] != false,
      textSize: j['textSize'] is num ? (j['textSize'] as num).toInt().clamp(1, 7) : 4,
      align: _enum(StudioAlign.values, j['align'], StudioAlign.left),
      titlePosition: _enum(TitlePosition.values, j['titlePosition'], TitlePosition.top),
    );
  }
}

/// The message sent with the card (Share_SizeExport): plain words, no speed, the join link on its own line.
class StudioMessage {
  StudioMessage._();

  static String of(StudioSource s, StudioFacts f, {String link = ''}) {
    final lines = switch (s) {
      StudioSource.rideRecap => [
          [
            'Miles conquered',
            if (f.distanceText.isNotEmpty) ': ${f.distanceText}',
            if (f.to.isNotEmpty) ' to ${f.to}',
            if (f.riders >= 2) ' with a pack of ${f.riders}',
            '.',
          ].join(),
          'Ride with us on CoRoute.',
        ],
      StudioSource.rideInvite => [
          "You're riding with us: ${f.title.isEmpty ? 'a CoRoute ride' : f.title}",
          if (f.hasCode) 'Code ${f.code}',
        ],
      StudioSource.clubInvite => [
          'Join the pack: ${f.clubName.isEmpty ? f.title : f.clubName}',
          if (f.hasCode) 'Code ${f.code}',
        ],
    };
    final out = [for (final l in lines) if (!StudioText.mentionsSpeed(l)) l];
    if (link.trim().isNotEmpty) out.add(link.trim());
    return out.join('\n');
  }
}

/// Which templates this card's facts can fill. A template whose facts are missing shows "Needs ..." and cannot be
/// picked, so a card never shows an empty or made-up line.
class StudioAvailability {
  StudioAvailability._();

  /// Null when [t] can be drawn from [f]; else what it needs, in plain words.
  static String? missing(StudioTemplate t, StudioFacts f) => switch (t) {
        StudioTemplate.clubStampPoster || StudioTemplate.clubRideInvite => f.hasClub ? null : 'Needs a club or crew ride',
        StudioTemplate.dateBadge || StudioTemplate.countdown => f.date == null ? 'Needs a ride date' : null,
        StudioTemplate.joinWithCode || StudioTemplate.qrJoin => f.hasCode ? null : 'Needs a join code',
        StudioTemplate.meetupPoint => f.meetAt.trim().isEmpty ? 'Needs a meet-up point' : null,
        StudioTemplate.rulesTeaser => f.rules.isEmpty ? 'Needs club rules' : null,
        StudioTemplate.welcomeMembers => f.newMembers.isEmpty ? 'Needs new members this month' : null,
        StudioTemplate.nextRidePoster => f.date == null ? 'Needs a planned club ride' : null,
        StudioTemplate.monthlyRecap => 'Club month totals come later',
        // v3.62 templates v2: cards built around the distance never print "0" or an empty sign.
        StudioTemplate.minimal || StudioTemplate.odometer || StudioTemplate.nightRide => f.distanceKm > 0 ? null : 'Needs a distance',
        StudioTemplate.roadSign => f.to.trim().isNotEmpty || f.distanceKm > 0 ? null : 'Needs a place or a distance',
        StudioTemplate.boardingPass => f.from.trim().isNotEmpty && f.to.trim().isNotEmpty ? null : 'Needs start and end towns',
        _ => null,
      };
}
