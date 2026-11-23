import 'package:flutter_test/flutter_test.dart';
import 'package:kaptura/widgets/recording_bar.dart';

void main() {
  test('formatDuration', () {
    expect(formatDuration(const Duration(seconds: 65)), '01:05');
    expect(formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
  });
}
