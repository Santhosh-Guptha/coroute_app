import 'package:coroute_app/domain/explore/destinations.dart';
import 'package:flutter_test/flutter_test.dart';

/// v3.60.0 review (device QA): "Nearest: … · ~18,130 km" on a "near you" card reads "far from you".
void main() {
  test('near distances keep their label, very far ones say "far from you"', () {
    expect(ExploreRanking.nearKmLabel(62), ExploreRanking.kmLabel(62));
    expect(ExploreRanking.nearKmLabel(300), ExploreRanking.kmLabel(300));
    expect(ExploreRanking.nearKmLabel(301), 'far from you');
    expect(ExploreRanking.nearKmLabel(18130), 'far from you');
    expect(ExploreRanking.nearKmLabel(null), '');
  });
}
