import 'package:shared_preferences/shared_preferences.dart';

/// Whether this device stores and forwards distant mail (GxsTrans, service
/// 0x0230) for friends. Off by default to save battery, since the app has no
/// mail screens of its own.
class MailRelayPreference {
  static const String _key = 'gxs_mail_relay_enabled';

  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_key) ?? false;
  }

  static Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, enabled);
  }
}
