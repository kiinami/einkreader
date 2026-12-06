import 'package:shared_preferences/shared_preferences.dart';

/// One-shot cleanup of preferences left behind by features that no longer
/// exist: public profiles, in-app feedback and the email inbox plugin.
class LegacyCleanup {
  LegacyCleanup._();

  /// Removes preferences belonging to the deleted profile, feedback and
  /// email-inbox features.
  static Future<void> run() async {
    final prefs = await SharedPreferences.getInstance();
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
  }
}
