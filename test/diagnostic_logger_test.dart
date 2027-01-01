import 'package:asmr_club_client/services/diagnostics/diagnostic_logger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final logger = DiagnosticLogger.instance;

  group('DiagnosticLogger.sanitizeText', () {
    test('removes content uris, urls, unix paths and windows paths', () {
      const raw =
          'failed content://com.example.provider/tree/a '
          'url=https://example.com/cover.jpg?token=secret '
          'file=/storage/emulated/0/Android/data/secret/audio.m4s '
          'win="D:\\Users\\name\\Music\\private.mp3"';

      final sanitized = logger.sanitizeText(raw);

      expect(sanitized, isNot(contains('content://')));
      expect(sanitized, isNot(contains('example.com')));
      expect(sanitized, isNot(contains('secret')));
      expect(sanitized, isNot(contains('private.mp3')));
      expect(sanitized, contains('<content-uri>'));
      expect(sanitized, contains('<url>'));
      expect(sanitized, contains('<path>'));
    });

    test('keeps non-sensitive error details intact', () {
      const raw = 'PlatformException(error, file not found, null, null)';
      expect(logger.sanitizeText(raw), raw);
    });
  });

  group('DiagnosticLogger.pathHash', () {
    test('is stable for the same path and different for another path', () {
      final first = logger.pathHash('/storage/emulated/0/Music/a.mp3');
      final second = logger.pathHash('/storage/emulated/0/Music/a.mp3');
      final other = logger.pathHash('/storage/emulated/0/Music/b.mp3');

      expect(first, isNotNull);
      expect(first, hasLength(16));
      expect(first, second);
      expect(first, isNot(other));
      expect(first, isNot(contains('Music')));
    });

    test('handles empty and null input', () {
      expect(logger.pathHash(null), isNull);
      expect(logger.pathHash(''), isNull);
    });
  });
}
