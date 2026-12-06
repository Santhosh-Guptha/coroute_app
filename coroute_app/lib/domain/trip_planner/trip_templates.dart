/// v3.62 trip planner templates. The gateway keeps the same list in gateway/src/trip_templates.json (GET
/// /api/trip-templates); test/domain/trip_planner/trip_templates_reconcile_test.dart keeps both equal. The carry items
/// reuse the v3.57.7 checklist's automatic items (emergency contact, Medical ID) from TripChecklist.
library;

import '../trips/trip_checklist.dart';
import 'trip_planner_models.dart';

class TemplateStop {
  const TemplateStop(this.kind, this.name, this.at, [this.waitMin = 0]);
  final StopKind kind;
  final String name;
  final String at;
  final int waitMin;
}

class TemplateDay {
  const TemplateDay(this.kind, this.title, this.startAt, this.stops, this.stayArea);
  final DayKind kind;
  final String title;
  final String startAt;
  final List<TemplateStop> stops;
  final String stayArea;
}

class TripTemplate {
  const TripTemplate({required this.id, required this.name, required this.summary, required this.days, required this.carry, required this.luggage});
  final String id;
  final String name;
  final String summary;
  final List<TemplateDay> days;
  final List<String> carry;
  final Luggage luggage;

  /// The itinerary of this template from [startDate] ('YYYY-MM-DD' or '').
  Itinerary itinerary({String startDate = ''}) {
    var seed = 0;
    return Itinerary(startDate: startDate, days: [
      for (var i = 0; i < days.length; i++)
        PlanDay(
          n: i + 1,
          kind: days[i].kind,
          title: days[i].title,
          start: PlanStart(name: i > 0 ? days[i - 1].stayArea : '', at: days[i].startAt),
          stops: [for (final s in days[i].stops) PlanStop(id: 't${(seed++).toRadixString(36)}', kind: s.kind, name: s.name, at: s.at, waitMin: s.waitMin)],
          stay: days[i].stayArea.isEmpty ? null : PlanStay(area: days[i].stayArea),
        ),
    ]);
  }

  /// The carry list of this template (Required / Suggested and categories from [TripTemplates.carryItems]).
  List<ChecklistItem> carryList() => [for (final id in carry) ?TripTemplates.carryItems[id]];
}

class TripTemplates {
  TripTemplates._();

  static const _m = StopKind.food, _f = StopKind.fuel, _r = StopKind.regroup, _v = StopKind.sight;

  /// Every carry item a template can use (ids match the gateway JSON). 'contact' / 'medid' (auto 'medical') are the checklist's
  /// automatic items: CoRoute ticks them itself when the emergency contact / Medical ID are set.
  static final Map<String, ChecklistItem> carryItems = {
    'helmet': const ChecklistItem(id: 'helmet', text: 'Full-face helmet (ISI)', required: true, category: 'gear'),
    'jacket': const ChecklistItem(id: 'jacket', text: 'Riding jacket with armour', required: true, category: 'gear'),
    'gloves': const ChecklistItem(id: 'gloves', text: 'Gloves', required: true, category: 'gear'),
    'boots': const ChecklistItem(id: 'boots', text: 'Riding boots', required: true, category: 'gear'),
    'knees': const ChecklistItem(id: 'knees', text: 'Knee guards', category: 'gear'),
    'thermals': const ChecklistItem(id: 'thermals', text: 'Thermals and a warm layer', required: true, category: 'gear'),
    'licence': const ChecklistItem(id: 'licence', text: 'Licence', required: true, category: 'docs'),
    'papers': const ChecklistItem(id: 'papers', text: 'RC, insurance, PUC', required: true, category: 'docs'),
    'photoid': const ChecklistItem(id: 'photoid', text: 'Photo ID for the stay', required: true, category: 'docs'),
    'permit': const ChecklistItem(id: 'permit', text: 'Area permit copies', category: 'docs'),
    'meds': const ChecklistItem(id: 'meds', text: 'Your own medicines', required: true, category: 'medical'),
    'firstaid': const ChecklistItem(id: 'firstaid', text: 'First-aid kit (one per 4 bikes)', category: 'medical'),
    'altitude': const ChecklistItem(id: 'altitude', text: 'Altitude sickness tablets (ask your doctor)', category: 'medical'),
    'puncture': const ChecklistItem(id: 'puncture', text: 'Puncture kit and inflator', required: true, category: 'tools'),
    'lube': const ChecklistItem(id: 'lube', text: 'Chain lube', category: 'tools'),
    'cables': const ChecklistItem(id: 'cables', text: 'Clutch and throttle cable', category: 'tools'),
    'rainsuit': const ChecklistItem(id: 'rainsuit', text: 'Rain suit and boot covers', required: true, category: 'rain'),
    'drybag': const ChecklistItem(id: 'drybag', text: 'Dry bags for papers', category: 'rain'),
    'phelmet': const ChecklistItem(id: 'phelmet', text: 'Pillion helmet and gloves', required: true, category: 'pillion'),
    'pjacket': const ChecklistItem(id: 'pjacket', text: 'Pillion jacket', category: 'pillion'),
    'contact': const ChecklistItem(id: 'contact', text: 'Emergency contact set in CoRoute', required: true, auto: 'contact', category: 'medical'),
    // v3.62: id 'medid', not 'medical' (a key the offline cache strips from my ticks; auto stays 'medical').
    'medid': const ChecklistItem(id: 'medid', text: 'Medical ID filled in', auto: 'medical', category: 'medical'),
  };

  static const List<TripTemplate> all = [
    TripTemplate(
      id: 'blank',
      name: 'Blank trip',
      summary: 'Start with one day',
      days: [TemplateDay(DayKind.ride, '', '06:00', [], '')],
      carry: ['helmet', 'jacket', 'gloves', 'licence', 'papers', 'contact', 'medid'],
      luggage: Luggage(saddleL: 0, tankL: 10, backpack: Backpack.small),
    ),
    TripTemplate(
      id: 'weekend_ghat',
      name: 'Weekend ghat run',
      summary: '2 days, stay 1 night, Required gear, papers, rain kit',
      days: [
        TemplateDay(DayKind.ride, 'Out to the ghats', '06:00', [TemplateStop(_f, 'Fuel before the ghat', '07:00', 10), TemplateStop(_m, 'Breakfast', '08:15', 40), TemplateStop(_r, 'Regroup at the ghat foot', '10:30', 10)], 'Stay town'),
        TemplateDay(DayKind.ride, 'Back home', '07:00', [TemplateStop(_m, 'Breakfast', '08:30', 40), TemplateStop(_f, 'Fuel', '11:00', 10)], ''),
      ],
      carry: ['helmet', 'jacket', 'gloves', 'boots', 'knees', 'licence', 'papers', 'photoid', 'meds', 'firstaid', 'puncture', 'rainsuit', 'drybag', 'contact', 'medid'],
      luggage: Luggage(saddleL: 20, tankL: 10, backpack: Backpack.small),
    ),
    TripTemplate(
      id: 'long_weekend',
      name: 'Long weekend, 4 to 5 days',
      summary: 'Days with stays, a rest day, full carry list and luggage limits',
      days: [
        TemplateDay(DayKind.ride, 'Day 1', '06:00', [TemplateStop(_f, 'Fuel', '07:00', 10), TemplateStop(_m, 'Breakfast', '08:15', 40), TemplateStop(_r, 'Regroup', '11:00', 10)], 'Night 1 town'),
        TemplateDay(DayKind.ride, 'Day 2', '06:00', [TemplateStop(_f, 'Fuel', '07:00', 10), TemplateStop(_m, 'Breakfast', '08:15', 40), TemplateStop(_v, 'Viewpoint', '10:00', 20)], 'Night 2 town'),
        TemplateDay(DayKind.rest, 'Rest day', '', [], 'Night 2 town'),
        TemplateDay(DayKind.ride, 'Day 4', '06:30', [TemplateStop(_m, 'Breakfast', '08:30', 40), TemplateStop(_r, 'Regroup', '11:00', 10)], 'Night 4 town'),
        TemplateDay(DayKind.ride, 'Home', '07:00', [TemplateStop(_m, 'Breakfast', '08:30', 40), TemplateStop(_f, 'Fuel', '11:00', 10)], ''),
      ],
      carry: ['helmet', 'jacket', 'gloves', 'boots', 'knees', 'licence', 'papers', 'photoid', 'meds', 'firstaid', 'puncture', 'lube', 'cables', 'rainsuit', 'drybag', 'phelmet', 'pjacket', 'contact', 'medid'],
      luggage: Luggage(saddleL: 20, tankL: 10, backpack: Backpack.small, note: 'About 15 kg in all. Nothing on the tail rack above the tail light.'),
    ),
    TripTemplate(
      id: 'himalayan_week',
      name: 'Himalayan week',
      summary: '7 days, altitude rest day, cold and spares list',
      days: [
        TemplateDay(DayKind.ride, 'Day 1', '06:00', [TemplateStop(_f, 'Fuel', '07:00', 10), TemplateStop(_m, 'Breakfast', '08:30', 40)], 'Night 1 town'),
        TemplateDay(DayKind.ride, 'Day 2', '06:30', [TemplateStop(_m, 'Breakfast', '08:30', 40), TemplateStop(_r, 'Regroup before the pass', '11:00', 15)], 'Night 2 town'),
        TemplateDay(DayKind.rest, 'Altitude rest day', '', [], 'Night 2 town'),
        TemplateDay(DayKind.ride, 'Day 4', '07:00', [TemplateStop(_f, 'Last fuel for a while', '07:30', 15), TemplateStop(_r, 'Regroup at the top', '11:30', 15)], 'Night 4 town'),
        TemplateDay(DayKind.ride, 'Day 5', '07:00', [TemplateStop(_m, 'Breakfast', '08:30', 40), TemplateStop(_v, 'Viewpoint', '11:00', 20)], 'Night 5 town'),
        TemplateDay(DayKind.ride, 'Day 6', '07:00', [TemplateStop(_m, 'Breakfast', '08:30', 40), TemplateStop(_r, 'Regroup', '12:00', 10)], 'Night 6 town'),
        TemplateDay(DayKind.ride, 'Home', '06:30', [TemplateStop(_m, 'Breakfast', '08:30', 40), TemplateStop(_f, 'Fuel', '11:00', 10)], ''),
      ],
      carry: ['helmet', 'jacket', 'gloves', 'boots', 'knees', 'thermals', 'licence', 'papers', 'photoid', 'permit', 'meds', 'firstaid', 'altitude', 'puncture', 'lube', 'cables', 'rainsuit', 'drybag', 'phelmet', 'pjacket', 'contact', 'medid'],
      luggage: Luggage(saddleL: 30, tankL: 10, backpack: Backpack.small, note: 'Pack warm layers on top. Keep the bike balanced side to side.'),
    ),
  ];

  static TripTemplate? byId(String id) {
    for (final t in all) {
      if (t.id == id) return t;
    }
    return null;
  }
}
