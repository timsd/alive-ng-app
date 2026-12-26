import 'package:appwrite/appwrite.dart';
import 'web_launch_params.dart';

/// Web implementation: clears Appwrite's localStorage cookieFallback key.
Future<void> clearLocalAppwriteCookies(Client client) async {
  clearAppwriteCookieFallback();
}
