import 'package:coroute_app/data/services/feature_flags_service.dart';

/// The new-screen switches that are ON by default since 3 Dec 2026 (owner). Tests of the "switch off" layouts start
/// from this map so they keep showing the old screens.
const Map<String, bool> newScreensOff = {
  FeatureFlagsService.roadCredFlag: false,
  FeatureFlagsService.ridingPrivacyFlag: false,
  FeatureFlagsService.clubJoinRulesFlag: false,
  FeatureFlagsService.reviewsV2Flag: false,
  FeatureFlagsService.redesignV362Flag: false,
  FeatureFlagsService.homeStoriesV3Flag: false,
  'declutterMerge': false,
  'findAnything': false,
  'homeNextSteps': false,
  'settingsSearch': false,
};
