import 'package:einkreader/services/river_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the first visit has no anchor', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final visit = await RiverSession(prefs).beginVisit(1000);

    expect(visit.anchorAt, isNull);
    expect(visit.newSession, isTrue);
    expect(prefs.getInt(RiverSession.startedKey), 1000);
  });

  test('a visit at 30 minutes anchors at the previous pause', () async {
    SharedPreferences.setMockInitialValues({RiverSession.pauseKey: 1000});
    final prefs = await SharedPreferences.getInstance();

    final session = RiverSession(prefs);
    final visit = await session.beginVisit(1000 + RiverSession.inactivityMs);

    expect(visit.anchorAt, 1000);
    expect(visit.newSession, isTrue);
    expect(prefs.getInt(RiverSession.anchorKey), 1000);
    expect(
      prefs.getInt(RiverSession.startedKey),
      1000 + RiverSession.inactivityMs,
    );
  });

  test('a resume within 30 minutes keeps the session anchor', () async {
    SharedPreferences.setMockInitialValues({
      RiverSession.pauseKey: 1000,
      RiverSession.anchorKey: 500,
      RiverSession.startedKey: 900,
    });
    final prefs = await SharedPreferences.getInstance();

    final visit = await RiverSession(prefs).beginVisit(1001);

    expect(visit.anchorAt, 500);
    expect(visit.newSession, isFalse);
    expect(prefs.getInt(RiverSession.anchorKey), 500);
    expect(prefs.getInt(RiverSession.startedKey), 900);
  });

  test('pause records the time without moving the anchor', () async {
    SharedPreferences.setMockInitialValues({RiverSession.anchorKey: 500});
    final prefs = await SharedPreferences.getInstance();

    await RiverSession(prefs).pause(1000);

    expect(prefs.getInt(RiverSession.pauseKey), 1000);
    expect(prefs.getInt(RiverSession.anchorKey), 500);
  });
}
