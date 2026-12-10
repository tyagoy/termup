import 'package:flutter_test/flutter_test.dart';
import 'package:termup/terminal_controller.dart';

void main() {
  group('detectShellPrompt', () {
    test('accepts shell prompts', () {
      expect(detectShellPrompt(r'[tiago@tiago-pc system-docs]$'), isNotNull);
      expect(
        detectShellPrompt(r'ubuntu@ip-10-0-17-110:/var/www/deliveryapp$'),
        isNotNull,
      );
      expect(detectShellPrompt(r'root@host:~#'), isNotNull);
      expect(detectShellPrompt(r'user@host /path>'), isNotNull);
      expect(detectShellPrompt('❯'), isNotNull);
      expect(detectShellPrompt('λ'), isNotNull);
      expect(detectShellPrompt(r'$'), isNotNull);
      expect(detectShellPrompt(r'#'), isNotNull);
    });

    test('rejects REPL and database prompts', () {
      expect(detectShellPrompt('1.9.3-p551 :001 >'), isNull);
      expect(detectShellPrompt('>>> '), isNull);
      expect(detectShellPrompt('deliveryapp=#'), isNull);
      expect(detectShellPrompt('(idle)=#'), isNull);
      expect(detectShellPrompt('mysql>'), isNull);
      expect(detectShellPrompt('node>'), isNull);
      expect(detectShellPrompt('plain output'), isNull);
      expect(detectShellPrompt(''), isNull);
    });
  });
}
