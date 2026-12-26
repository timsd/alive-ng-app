import 'dart:io';

import 'package:appwrite/appwrite.dart';
import 'package:flutter/foundation.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider/path_provider.dart';

/// IO (Android/iOS/Desktop) implementation: wipes Appwrite's in-memory and
/// persisted `PersistCookieJar` (`<appDocDir>/cookies`) so a deleted or
/// revoked account's session cookie can never shadow a fresh login.
Future<void> clearLocalAppwriteCookies(Client client) async {
  try {
    final dynamic ioClient = client;
    final dynamic jar = ioClient.cookieJar;
    if (jar != null) {
      await jar.deleteAll();
    }
  } catch (e) {
    debugPrint('cookieJar.deleteAll note: $e');
  }
  try {
    final appDocDir = await getApplicationDocumentsDirectory();
    final cookieDir = Directory('${appDocDir.path}/cookies');
    if (await cookieDir.exists()) {
      await for (final entity in cookieDir.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    }
  } catch (e) {
    debugPrint('Local cookie directory cleanup note: $e');
  }
}
