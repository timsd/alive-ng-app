import 'package:appwrite/appwrite.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alive_flutter_app/config/chat_config.dart';
import 'package:alive_flutter_app/l10n/generated/app_localizations.dart';
import 'package:alive_flutter_app/l10n/widget_localizations.dart';
import 'package:alive_flutter_app/models/chat_models.dart';
import 'package:alive_flutter_app/screens/chat/chat_input_widget.dart';
import 'package:alive_flutter_app/utils/app_exception.dart';
import 'package:alive_flutter_app/utils/error_handler.dart';

void main() {
  group('Chat Error Sanitization & Resilience', () {
    test('ErrorHandler strips DatabaseException network and HTTP errors cleanly',
        () {
      final networkWrapped = DatabaseException(
        'Failed to delete message: ClientException: Failed to fetch',
        originalError: AppwriteException('Failed to fetch', 0, ''),
      );
      expect(
        ErrorHandler.getUserFriendlyMessage(networkWrapped),
        'Unable to connect to the server. Please check your internet connection and try again.',
      );

      final forbiddenWrapped = DatabaseException(
        'Technical error',
        originalError: AppwriteException('Forbidden', 403, 'permission_denied'),
      );
      expect(
        ErrorHandler.getUserFriendlyMessage(forbiddenWrapped),
        'You do not have permission to perform this action.',
      );

      final expiredWrapped = DatabaseException(
        'Technical error',
        originalError:
            AppwriteException('Unauthorized', 401, 'user_unauthorized'),
      );
      expect(
        ErrorHandler.getUserFriendlyMessage(expiredWrapped),
        'Your session has expired. Please sign in to continue.',
      );
    });

    test('ErrorHandler never leaks raw Dart runtime or schema errors', () {
      final unmodifiableErr = DatabaseException(
        'Unsupported operation: Cannot remove from an unmodifiable list',
      );
      final msg1 = ErrorHandler.getUserFriendlyMessage(unmodifiableErr);
      expect(msg1.toLowerCase(), isNot(contains('unmodifiable')));
      expect(msg1.toLowerCase(), isNot(contains('unsupported operation')));

      final schemaErr = Exception('Unknown attribute: "is_private"');
      final msg2 = ErrorHandler.getUserFriendlyMessage(schemaErr);
      expect(msg2.toLowerCase(), isNot(contains('unknown attribute')));
      expect(msg2.toLowerCase(), isNot(contains('is_private')));
    });

    test('ChatConfig supports expanded attachment formats and MIME types', () {
      const cfg = ChatConfig.fileUpload;
      for (final ext in ['jpg', 'png', 'webp', 'pdf', 'docx', 'xlsx', 'pptx']) {
        expect(cfg.allowedFileExtensions, contains(ext));
      }
      expect(cfg.allowedMimeTypes, contains('image/webp'));
      expect(
        cfg.allowedMimeTypes,
        contains(
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        ),
      );
      expect(
        cfg.allowedMimeTypes,
        contains(
          'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        ),
      );
    });

    test('Mutable list clone permits edit replacement and delete without crash',
        () {
      final unmodifiable = List<String>.unmodifiable(['msg1', 'msg2', 'msg3']);
      final mutable = List<String>.from(unmodifiable);

      // Simulate edit replace & delete
      mutable[1] = 'msg2_edited';
      mutable.removeWhere((id) => id == 'msg1');

      expect(mutable, equals(['msg2_edited', 'msg3']));
    });
  });

  group('ChatInputWidget Layout Regression', () {
    testWidgets('Signed-out chat bar stays compact in dark mode',
        (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          themeMode: ThemeMode.dark,
          darkTheme: ThemeData.dark(useMaterial3: true).copyWith(
            cardColor: const Color(0xFF141F2D),
            colorScheme: const ColorScheme.dark(
              primary: Color(0xFFE7D39B),
              onPrimary: Color(0xFF1A1404),
            ),
          ),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            AppMaterialDelegate(),
            AppCupertinoDelegate(),
            GlobalWidgetsLocalizations.delegate,
          ],
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ChatInputWidget(
                controller: controller,
                onSendMessage: (_) {},
                onTagSearch: (_) async => <TaggedEntity>[],
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final boxSize = tester.getSize(find.byType(ChatInputWidget));
      expect(boxSize.height, lessThan(90));
    });
  });
}
