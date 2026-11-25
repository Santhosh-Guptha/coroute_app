import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../../data/services/tile_cache_service.dart';
import '../constants/app_constants.dart';
import 'app_theme.dart';

/// Dims map tiles in the dark theme so a night ride is not a bright white
/// screen (easier on the eyes, and an OLED screen draws less power).
///
/// Only the OSM light tiles exist (offline packs depend on that URL), so the
/// dark map is made on the phone: [softDarkTileBuilder] turns the tile into
/// a low-contrast, slightly warm charcoal map instead of the stark
/// black-and-white of a plain colour inversion.
Widget Function(BuildContext, Widget, TileImage)? get mapTileBuilder => AppTheme.isLight ? _scopedTileBuilder : softDarkTileBuilder;

/// v3.57.5: forces the soft dark map below it in the light theme too (the ride replay is always a night map,
/// so the riders' glowing trails stand out).
class DarkMapScope extends InheritedWidget {
  const DarkMapScope({super.key, required super.child});

  static bool of(BuildContext context) => context.getInheritedWidgetOfExactType<DarkMapScope>() != null;

  @override
  bool updateShouldNotify(DarkMapScope oldWidget) => false;
}

Widget _scopedTileBuilder(BuildContext context, Widget tileWidget, TileImage tile) =>
    DarkMapScope.of(context) ? ColorFiltered(colorFilter: softDarkTileFilter, child: tileWidget) : tileWidget;

/// Luminance-inverted grey with a compressed range: white land becomes
/// about #23272C (close to the dark surface token) and black labels become
/// a warm grey about #A5A29B, so nothing on the map glows.
const ColorFilter softDarkTileFilter = ColorFilter.matrix(<double>[
  -0.2126 * 0.5098, -0.7152 * 0.5098, -0.0722 * 0.5098, 0, 165, //
  -0.2126 * 0.4824, -0.7152 * 0.4824, -0.0722 * 0.4824, 0, 162, //
  -0.2126 * 0.4353, -0.7152 * 0.4353, -0.0722 * 0.4353, 0, 155, //
  0, 0, 0, 1, 0, //
]);

Widget softDarkTileBuilder(BuildContext context, Widget tileWidget, TileImage tile) =>
    ColorFiltered(colorFilter: softDarkTileFilter, child: tileWidget);

/// The tile source every map uses (3.16): tiles saved on the phone first, the
/// network after, both with the app's User-Agent. Plain network when the cache
/// could not be opened. Backed by shared HTTP client to prevent client disposal crashes.
///
/// [pastTrip] (trip report, replay, trip history map; Nov 11): the online map first with nothing
/// saved, and any saved tile only when offline. Past trips never download an offline map.
TileProvider appTileProvider({bool pastTrip = false}) {
  final cache = TileCache.instance;
  if (cache == null) {
    return NetworkTileProvider(
      headers: {'User-Agent': AppConstants.osmUserAgent},
      httpClient: TileCache.sharedHttpClient,
    );
  }
  return CachedTileProvider(cache: cache, client: TileCache.sharedHttpClient, pastTrip: pastTrip);
}

/// The OSM tile layer for every map: theme-aware tiles through [appTileProvider].
/// [panBuffer] 0 under data saver (no extra ring of tiles around the screen).
/// [keepBuffer] retains intermediate zoom levels in memory during zoom transitions.
TileLayer appTileLayer({int panBuffer = 1, int keepBuffer = 3, bool pastTrip = false}) => TileLayer(
      tileBuilder: mapTileBuilder,
      urlTemplate: AppConstants.osmTileUrl,
      userAgentPackageName: AppConstants.osmUserAgent,
      tileProvider: appTileProvider(pastTrip: pastTrip),
      panBuffer: panBuffer,
      keepBuffer: keepBuffer,
      minZoom: 2.0,
      maxZoom: 20.0,
      minNativeZoom: 1,
      maxNativeZoom: 19,
      tileBounds: LatLngBounds(
        const LatLng(-85.05112878, -180.0),
        const LatLng(85.05112878, 180.0),
      ),
      errorImage: MemoryImage(CachedTileImage.transparentPngBytes),
    );
