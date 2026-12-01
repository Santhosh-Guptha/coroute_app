import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/places/poi_category.dart';

/// Map icon and colour per place category (same in light and dark: white icon on a coloured disc).
extension PoiCategoryStyle on PoiCategory {
  IconData get icon => switch (this) {
        PoiCategory.fuel => Icons.local_gas_station_rounded,
        PoiCategory.ev => Icons.ev_station_rounded,
        PoiCategory.food => Icons.restaurant_rounded,
        PoiCategory.hospital => Icons.local_hospital_rounded,
        PoiCategory.police => Icons.local_police_rounded,
        PoiCategory.pharmacy => Icons.local_pharmacy_rounded,
        PoiCategory.mechanic => Icons.build_rounded,
        PoiCategory.atm => Icons.local_atm_rounded,
        PoiCategory.stay => Icons.hotel_rounded,
        PoiCategory.toilet => Icons.wc_rounded,
        PoiCategory.viewpoint => Icons.landscape_rounded,
        PoiCategory.heritage => Icons.account_balance_rounded, // 3.55
      };

  Color get color => switch (this) {
        PoiCategory.fuel => PoiPalette.fuel,
        PoiCategory.ev => PoiPalette.ev,
        PoiCategory.food => PoiPalette.food,
        PoiCategory.hospital => PoiPalette.hospital,
        PoiCategory.police => PoiPalette.police,
        PoiCategory.pharmacy => PoiPalette.pharmacy,
        PoiCategory.mechanic => PoiPalette.mechanic,
        PoiCategory.atm => PoiPalette.atm,
        PoiCategory.stay => PoiPalette.stay,
        PoiCategory.toilet => PoiPalette.toilet,
        PoiCategory.viewpoint => PoiPalette.viewpoint,
        PoiCategory.heritage => PoiPalette.heritage, // 3.55: bronze, distinct from mechanic brown
      };
}
