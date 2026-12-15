import 'package:cinefinder/screens/home.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('hero height is proportional across phones', () {
    // Logical sizes: S24 Ultra / Pixel 9 Pro ~412x915, iPhone 14 Pro 393x852.
    expect(heroCarouselHeight(const Size(412, 915)), closeTo(410.4, 0.1));
    expect(heroCarouselHeight(const Size(393, 852)), closeTo(389.9, 0.1));
    // Small Android and landscape: 52% screen cap wins.
    expect(heroCarouselHeight(const Size(360, 740)), closeTo(354.2, 0.1));
    expect(heroCarouselHeight(const Size(800, 360)), closeTo(187.2, 0.1));
    // Tablet capped, never whole screen.
    expect(heroCarouselHeight(const Size(800, 1280)), 520);
    for (final s in const [
      Size(412, 915),
      Size(393, 852),
      Size(360, 740),
      Size(320, 568),
    ]) {
      expect(heroCarouselHeight(s), lessThanOrEqualTo(s.height * 0.52));
      expect(heroCarouselHeight(s), lessThan(460));
    }
  });
}
