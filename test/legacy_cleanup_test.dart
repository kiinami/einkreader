import 'package:einkreader/services/legacy_cleanup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('removes profile/feedback/email prefs and keeps unrelated ones',
      () async {
    SharedPreferences.setMockInitialValues({
      'profile_secret_key': 'a' * 64,
      'profile_secret_key#p2': 'b' * 64,
      'profile_name': 'Xavier',
      'profile_username': 'xavier',
      'active_profile_id': 'p2',
      'previous_profile_id': 'default',
      'feedback_seen_baseline': '1',
      'feedback_synced_at': '2',
      'plugin_email_on': true,
      'share_last_profile': true,
      'nostr_npub': 'npub1x',
    });

    await LegacyCleanup.run();

    final prefs = await SharedPreferences.getInstance();
    for (final key in [
      'profile_secret_key', 'profile_secret_key#p2', 'profile_name',
      'profile_username', 'active_profile_id', 'previous_profile_id',
      'feedback_seen_baseline', 'feedback_synced_at', 'plugin_email_on',
      'share_last_profile',
    ]) {
      expect(prefs.get(key), isNull, reason: '$key should be removed');
    }
    expect(prefs.getString('nostr_npub'), 'npub1x');
  });
}
