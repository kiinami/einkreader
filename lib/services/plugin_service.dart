import 'package:shared_preferences/shared_preferences.dart';

/// Plugins add sources or channels to share content (Twitter); they run on
/// third-party APIs and are toggled per device.
class PluginService {
  PluginService._();
  static final PluginService instance = PluginService._();

  static const _kTwitterOn = 'plugin_twitter_on';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  Future<bool> get twitterOn async =>
      (await _prefs).getBool(_kTwitterOn) ?? false;

  Future<void> setTwitterOn(bool on) async =>
      (await _prefs).setBool(_kTwitterOn, on);

  /// A plugin is active when toggled on.
  Future<bool> get twitterActive => twitterOn;
}
