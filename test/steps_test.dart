import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/data/models/track.dart';
import 'package:roamly/features/tracking/hike_person.dart';
import 'package:roamly/services/step_service.dart';

void main() {
  test('steps add up over pauses and survive a phone restart', () {
    final t = StepTally()..begin();
    expect(t.update(-1), 0, reason: 'no reading yet');
    t.update(10000); // sensor counts since boot
    expect(t.update(10450), 450);
    expect(t.end(), 450); // pause
    t.begin();
    t.update(11000); // walked without recording in between: not counted
    expect(t.update(11100), 550);
    t.update(40); // restart: sensor back near zero
    expect(t.update(140), 550 + 140);
  });

  test('restored recording continues from the saved steps', () {
    final t = StepTally(1200)..begin();
    t.update(500);
    expect(t.update(800), 1500);
  });

  test('estimate and formatting', () {
    expect(estimateSteps(1200), 1667);
    expect(formatSteps(12345), '12.345');
    expect(formatSteps(999), '999');
    expect(formatSteps(1000000), '1.000.000');
  });

  test('height profile: distance along the track, smoothed heights, points without height skipped', () {
    final t0 = DateTime(2026, 12, 26, 15);
    final pts = [
      for (var i = 0; i < 20; i++)
        TrackPoint(
          lat: 50.89 + i * 0.0009, // ~100 m per step
          lon: 11.21,
          time: t0.add(Duration(seconds: 60 * i)),
          ele: i == 5 ? null : 300.0 + i,
        ),
    ];
    final s = ElevationSeries.of(pts);
    expect(s.distM.length, 19);
    expect(s.totalM, closeTo(1900, 20));
    expect(s.minEle, greaterThanOrEqualTo(300));
    expect(s.maxEle, lessThanOrEqualTo(319));
    expect(ElevationSeries.of(const []).isEmpty, isTrue);
  });

  test('steps travel with the track to the partner', () {
    final t = Track(
      id: 'x',
      name: 'W',
      startedAt: DateTime(2026),
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      steps: 4321,
    );
    expect(Track.fromJson(t.toJson()).steps, 4321);
    expect(Track.fromJson({...t.toJson()}..remove('steps')).steps, isNull, reason: 'older app version');
  });
}
