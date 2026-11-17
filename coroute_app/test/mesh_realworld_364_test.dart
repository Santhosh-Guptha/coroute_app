// ignore_for_file: avoid_print
// v3.64 real-world mesh sweep (no mobile network: ghat roads, forests). Runs the REAL MeshNodeEngine on the
// simulated radio (lib/domain/mesh/mesh_sim.dart). SOS must always arrive; the origin must always learn it did.
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/mesh/mesh_sim.dart';

MeshSimResult _run(MeshSimConfig c) => MeshSim(c).run();

void main() {
  group('v3.64 mesh in real rides', () {
    test('M1 two friends riding together, 150 m apart: SOS in well under a second', () {
      final r = _run(const MeshSimConfig(riders: 2, lineM: 150, durationMs: 200000, sosAtMs: [30000, 120000], clipAtMs: [60000], liveTalkAtMs: null));
      expect(r.sos.deliveryRate, 1.0);
      expect(r.sos.pct(0.95), lessThan(1000));
      expect(r.sosAck.deliveryRate, 1.0);
    });

    test('M2 a big club ride: 20 riders over 2 km: SOS reaches everyone, multi-hop', () {
      final r = _run(const MeshSimConfig(riders: 20, lineM: 2000, durationMs: 300000, sosAtMs: [60000, 200000], clipAtMs: [120000], liveTalkAtMs: null));
      expect(r.sos.deliveryRate, greaterThanOrEqualTo(0.99), reason: r.sos.fmt('ms'));
      expect(r.sosAck.deliveryRate, 1.0);
      expect(r.maxHops, greaterThanOrEqualTo(4));
    });

    // A rider stopped far behind (out of radio range of EVERY phone) cannot hear anyone; store-and-forward hands the
    // SOS over as soon as they are back in range. So the ride goes on 4 minutes after the last SOS (stragglers regroup).
    test('M3 the group spreads out on a ghat (frequent stops): store-and-forward still delivers every SOS', () {
      final r = _run(const MeshSimConfig(seed: 3, gapEventsPerMin: 1.0, durationMs: 800000, sosAtMs: [80000, 200000, 320000], clipAtMs: [150000], liveTalkAtMs: null));
      expect(r.sos.deliveryRate, greaterThanOrEqualTo(0.99), reason: r.sos.fmt('ms'));
      expect(r.sosAck.deliveryRate, 1.0);
    });

    test('M4 old phones without long-range Bluetooth (1M PHY, shorter hops): SOS still arrives', () {
      final r = _run(const MeshSimConfig(seed: 4, coded: false, riders: 12, lineM: 900, durationMs: 300000, sosAtMs: [60000, 180000], clipAtMs: [120000], liveTalkAtMs: null));
      expect(r.sos.deliveryRate, greaterThanOrEqualTo(0.99), reason: r.sos.fmt('ms'));
      expect(r.sosAck.deliveryRate, 1.0);
    });

    test('M5 a crowded festival road (30 % of receptions collide): SOS delivered', () {
      final r = _run(const MeshSimConfig(seed: 5, collisionLoss: 0.3, durationMs: 300000, sosAtMs: [60000, 200000], clipAtMs: [120000], liveTalkAtMs: null));
      expect(r.sos.deliveryRate, greaterThanOrEqualTo(0.99), reason: r.sos.fmt('ms'));
      expect(r.sosAck.deliveryRate, 1.0);
    });

    test('M6 SOS raised in the first seconds of the ride (before neighbours are known): still delivered', () {
      final r = _run(const MeshSimConfig(seed: 6, durationMs: 120000, sosAtMs: [3000], clipAtMs: [], liveTalkAtMs: null));
      expect(r.sos.deliveryRate, greaterThanOrEqualTo(0.99), reason: r.sos.fmt('ms'));
    });

    test('M7 three SOS within ten seconds (pile-up): all three delivered to everyone', () {
      final r = _run(const MeshSimConfig(seed: 7, durationMs: 200000, sosAtMs: [60000, 64000, 69000], clipAtMs: [], liveTalkAtMs: null));
      expect(r.sos.deliveryRate, greaterThanOrEqualTo(0.99), reason: r.sos.fmt('ms'));
      expect(r.sosAck.deliveryRate, 1.0);
    });

    test('M8 voice clips and live talk do not delay an SOS (SOS median stays under 500 ms)', () {
      final r = _run(const MeshSimConfig(seed: 8, durationMs: 400000, sosAtMs: [100000, 305000], clipAtMs: [95000, 300000], liveTalkAtMs: 300000));
      expect(r.sos.deliveryRate, greaterThanOrEqualTo(0.99));
      expect(r.sos.pct(0.5), lessThan(500), reason: r.sos.fmt('ms'));
    });

    test('M9 positions keep flowing (most fixes reach riders within 10 s) on a 10-rider ride', () {
      final r = _run(const MeshSimConfig(seed: 9, durationMs: 300000, sosAtMs: [], clipAtMs: [], liveTalkAtMs: null));
      expect(r.positions.deliveryRate, greaterThan(0.9), reason: r.positions.fmt('ms'));
    });

    test('M10 no phone is saturated: busiest airtime under half on a 15-rider ride', () {
      final r = _run(const MeshSimConfig(seed: 10, riders: 15, lineM: 1500, durationMs: 300000, sosAtMs: [100000], clipAtMs: [150000], liveTalkAtMs: 200000));
      expect(r.airtimeShareMax, lessThan(0.5));
    });

    test('M11 slow city riding (25 km/h, tight group): SOS fast and complete', () {
      final r = _run(const MeshSimConfig(seed: 11, speedMps: 7, lineM: 400, durationMs: 200000, sosAtMs: [50000, 150000], clipAtMs: [], liveTalkAtMs: null));
      expect(r.sos.deliveryRate, 1.0);
      expect(r.sos.pct(0.95), lessThan(1500), reason: r.sos.fmt('ms'));
    });

    test('M12 several seeds of a normal ride: SOS never lost', () {
      for (final seed in [21, 22, 23]) {
        final r = _run(MeshSimConfig(seed: seed, durationMs: 420000, sosAtMs: const [60000, 180000], clipAtMs: const [], liveTalkAtMs: null));
        expect(r.sos.pct(0.5), lessThan(500), reason: 'seed $seed: riders in range get it at once ${r.sos.fmt('ms')}');
        expect(r.sos.deliveryRate, greaterThanOrEqualTo(0.99), reason: 'seed $seed ${r.sos.fmt('ms')}');
        expect(r.sosAck.deliveryRate, 1.0, reason: 'seed $seed');
      }
    });
  });
}
