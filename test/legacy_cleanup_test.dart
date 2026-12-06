import 'package:einkreader/services/legacy_cleanup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('removes profile/feedback/email prefs, keeps live ones, then stops',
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
      // Keys the live app still owns: they must survive the sweep.
      'plugin_twitter_on': true,
      'share_last_twitter': true,
      'reading_font_size': 20,
      'twitter_client_id': 'client',
      'nostr_npub': 'npub1x',
      'last_sync': 123,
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
    expect(prefs.getBool('plugin_twitter_on'), isTrue);
    expect(prefs.getBool('share_last_twitter'), isTrue);
    expect(prefs.getInt('reading_font_size'), 20);
    expect(prefs.getString('twitter_client_id'), 'client');
    expect(prefs.getString('nostr_npub'), 'npub1x');
    expect(prefs.getInt('last_sync'), 123);
    expect(prefs.getBool(LegacyCleanup.doneKey), isTrue);

    // A later key that happens to match a removed prefix is not swept: the
    // completion marker makes the cleanup truly one-shot.
    await prefs.setString('profile_after_cleanup', 'keep me');
    await LegacyCleanup.run();
    expect(prefs.getString('profile_after_cleanup'), 'keep me');
  });
}
