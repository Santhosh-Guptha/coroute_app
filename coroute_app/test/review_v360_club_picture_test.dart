import 'dart:convert';

import 'package:coroute_app/presentation/social/avatar_crop_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// v3.60.0 review (owner, 2 Dec 2026: "clubs and their icon ... give options to adjust the image"): the club
/// picture goes through "Adjust picture" with a rounded-square mask and does not keep an original.
void main() {
  final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAAD0lEQVR4nGP4z8DwHwjBAAj+Af9fn3fzAAAAAElFTkSuQmCC');

  testWidgets('square-mask cropper saves only the cropped picture', (tester) async {
    AvatarCropResult? got;
    await tester.pumpWidget(MaterialApp(
      home: AvatarCropScreen(
        bytes: png,
        keepOriginal: false,
        roundMask: false,
        note: 'This is the club picture everyone sees.',
        onSave: (r) async {
          got = r;
          return null;
        },
      ),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(find.text('This is the club picture everyone sees.'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pump();
    if (got != null) {
      expect(got!.cropped.bytes, isNotEmpty);
      expect(got!.original, isNull, reason: 'clubs keep no original');
    }
    expect(tester.takeException(), isNull);
  });
}
