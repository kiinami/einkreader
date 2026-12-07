import 'package:shared_preferences/shared_preferences.dart';

class RiverVisit {
  final int? anchorAt;
  final bool newSession;

  const RiverVisit({required this.anchorAt, required this.newSession});
}

class RiverSession {
  RiverSession(this.prefs);

  static const inactivityMs = 1800000;
  static const anchorKey = 'river_session_anchor_at';
  static const startedKey = 'river_session_started_at';
  static const pauseKey = 'river_last_pause_at';

  final SharedPreferences prefs;

  Future<RiverVisit> beginVisit(int nowMs) async {
    final pauseAt = prefs.getInt(pauseKey);
    if (pauseAt == null) {
      await prefs.setInt(startedKey, nowMs);
      return const RiverVisit(anchorAt: null, newSession: true);
    }

    if (nowMs - pauseAt >= inactivityMs) {
      await prefs.setInt(anchorKey, pauseAt);
      await prefs.setInt(startedKey, nowMs);
      return RiverVisit(anchorAt: pauseAt, newSession: true);
    }

    return RiverVisit(anchorAt: prefs.getInt(anchorKey), newSession: false);
  }

  Future<void> pause(int nowMs) async {
    await prefs.setInt(pauseKey, nowMs);
  }
}
