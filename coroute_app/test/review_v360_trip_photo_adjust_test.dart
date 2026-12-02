import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/domain/share/share_kit_models.dart';
import 'package:coroute_app/presentation/report/ride_share_card.dart';
import 'package:coroute_app/presentation/share/trip_photo_adjust_sheet.dart';

/// v3.60.0 review (owner, 2 Dec 2026: "sharing trip having the image upload, give options to adjust the
/// image"): move / zoom numbers for the share-card photo, and the Adjust photo sheet.
void main() {
  group('PhotoFraming', () {
    test('starts centred and clamps every number', () {
      expect(PhotoFraming.centred.isCentred, isTrue);
      const wild = PhotoFraming(zoom: 99, ax: -5, ay: 3);
      expect(wild.clamped(), const PhotoFraming(zoom: PhotoFraming.maxZoom, ax: -1, ay: 1));
      expect(const PhotoFraming(zoom: 0.2).clamped().zoom, 1);
      expect(const PhotoFraming(zoom: double.nan, ax: double.infinity).clamped(), PhotoFraming.centred);
    });

    test('the photo follows the finger, and less when zoomed in', () {
      final right = PhotoFraming.centred.pan(50, 0, 200, 400);
      expect(right.ax, lessThan(0), reason: 'dragging right brings the left part into view');
      expect(right.ay, 0);
      final down = PhotoFraming.centred.pan(0, 100, 200, 400);
      expect(down.ay, lessThan(0));
      final zoomedRight = const PhotoFraming(zoom: 2).pan(50, 0, 200, 400);
      expect(zoomedRight.ax.abs(), closeTo(right.ax.abs() / 2, 1e-9));
      expect(PhotoFraming.centred.pan(-10000, 10000, 200, 400), const PhotoFraming(ax: 1, ay: -1));
    });

    test('a zero-size frame changes nothing', () {
      expect(const PhotoFraming(zoom: 2, ax: 0.3).pan(10, 10, 0, 100), const PhotoFraming(zoom: 2, ax: 0.3));
    });

    test('zoomTo keeps the position', () {
      expect(const PhotoFraming(ax: 0.4, ay: -0.2).zoomTo(3), const PhotoFraming(zoom: 3, ax: 0.4, ay: -0.2));
    });

    test('TripCardConfig keeps the framing, and a new photo starts centred', () {
      final c = const TripCardConfig(photoPath: 'a.jpg').copyWith(framing: const PhotoFraming(zoom: 2, ax: 0.5));
      expect(c.framing, const PhotoFraming(zoom: 2, ax: 0.5));
      expect(c.copyWith(title: 'Nandi').framing, c.framing);
      expect(c.copyWith(photoPath: 'b.jpg').framing, PhotoFraming.centred);
      expect(c.copyWith(photoPath: null).framing, PhotoFraming.centred);
      expect(c.copyWith(framing: const PhotoFraming(zoom: 50)).framing.zoom, PhotoFraming.maxZoom);
    });
  });

  group('TripPhotoAdjustSheet', () {
    tearDown(() => AppTheme.use(AppPalette.dark));
    final data = RideShareData(tripName: 'Nandi Hills', date: DateTime(2026, 12, 1), distanceM: 62000, ridingMs: 7200000, riders: 4, stops: 1);

    for (final p in [AppPalette.dark, AppPalette.light]) {
      for (final scale in [1.0, 2.0]) {
        final label = '${p.isLight ? 'light' : 'dark'} x$scale';
        testWidgets('zoom, drag, Reset and Done return the framing ($label)', (tester) async {
          AppTheme.use(p);
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          PhotoFraming? result;
          await tester.pumpWidget(MaterialApp(
            theme: AppTheme.themeFor(p),
            home: MediaQuery(
              data: MediaQueryData(size: const Size(360, 800), textScaler: TextScaler.linear(scale), disableAnimations: true),
              child: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () async => result = await TripPhotoAdjustSheet.show(
                        context,
                        data: data,
                        config: const TripCardConfig(size: ShareCardSize.square),
                      ),
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
          ));
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          expect(find.text(TripPhotoAdjustSheet.title), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'no overflow at x$scale');

          // Zoom in with the slider, then drag the photo.
          final slider = tester.widget<Slider>(find.byKey(const Key('trip_photo_zoom_slider')));
          slider.onChanged!(2);
          await tester.pump();
          await tester.drag(find.byKey(const Key('trip_photo_adjust_preview')), const Offset(60, 0));
          await tester.pump();
          final reset = tester.widget<OutlinedButton>(find.byKey(const Key('trip_photo_reset')));
          expect(reset.onPressed, isNotNull);

          await tester.ensureVisible(find.byKey(const Key('trip_photo_done')));
          await tester.tap(find.byKey(const Key('trip_photo_done')));
          await tester.pumpAndSettle();
          expect(result, isNotNull);
          expect(result!.zoom, 2);
          expect(result!.ax, lessThan(0));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
