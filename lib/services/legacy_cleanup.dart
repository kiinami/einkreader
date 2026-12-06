import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

/// One-shot cleanup of preferences left behind by features that no longer
/// exist: public profiles, in-app feedback and the email inbox plugin.
class LegacyCleanup {
  LegacyCleanup._();

  /// Set once the cleanup has run, so a key created later (even one matching
  /// a removed prefix) is never touched again.
  static const doneKey = 'legacy_cleanup_v1_done';

  /// Removes preferences belonging to the deleted profile, feedback and
  /// email-inbox features. Runs before the first frame, so failures are
  /// logged and swallowed rather than blocking startup.
  static Future<void> run() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(doneKey) ?? false) return;
      final obsolete = prefs.getKeys().where((key) =>
          key.startsWith('profile_') ||
          key.startsWith('feedback_') ||
          key == 'active_profile_id' ||
          key == 'previous_profile_id' ||
          key == 'plugin_email_on' ||
          key == 'share_last_profile');
      for (final key in obsolete.toList()) {
        await prefs.remove(key);
      }
      await prefs.setBool(doneKey, true);
    } catch (e) {
      try {
        await AppLogService.instance.warn('Legacy cleanup failed: $e');
      } catch (_) {
        // Logging must not block startup either.
      }
    }
  }
}
