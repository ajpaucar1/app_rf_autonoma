// test/widget_test.dart
// Validación: la app debe dar los mismos resultados que la PaaS
// (backend/services/propagation_service.py). Valores de referencia
// calculados con las fórmulas de la PaaS.
// Escenario base: d = 5 km, hb = 30 m, hm = 1.5 m.

import 'package:flutter_test/flutter_test.dart';
import 'package:app_rf_autonoma/propagation.dart';

void main() {
  const d = 5.0;
  const tol = 0.01;

  group('Paridad con la PaaS', () {
    test('Free Space 900 MHz', () {
      expect(pathLoss(PropagationModel.freeSpace,
              const PropagationParams(frequencyMhz: 900), d),
          closeTo(105.50, tol));
    });

    test('Log-Distance 900 MHz, n = 3', () {
      expect(pathLoss(PropagationModel.logDistance,
              const PropagationParams(frequencyMhz: 900), d),
          closeTo(142.49, tol));
    });

    test('Okumura-Hata urbano, ciudad mediana', () {
      expect(pathLoss(PropagationModel.okumuraHata,
              const PropagationParams(frequencyMhz: 900), d),
          closeTo(151.02, tol));
    });

    test('Okumura-Hata urbano, ciudad grande', () {
      expect(
          pathLoss(
              PropagationModel.okumuraHata,
              const PropagationParams(
                  frequencyMhz: 900, citySize: CitySize.grande),
              d),
          closeTo(151.04, tol));
    });

    test('Okumura-Hata suburbano', () {
      expect(
          pathLoss(
              PropagationModel.okumuraHata,
              const PropagationParams(
                  frequencyMhz: 900, environment: Environment.suburbano),
              d),
          closeTo(141.08, tol));
    });

    test('Okumura-Hata rural', () {
      expect(
          pathLoss(
              PropagationModel.okumuraHata,
              const PropagationParams(
                  frequencyMhz: 900, environment: Environment.rural),
              d),
          closeTo(122.52, tol));
    });

    test('COST-231 1800 MHz urbano', () {
      expect(pathLoss(PropagationModel.cost231Hata,
              const PropagationParams(frequencyMhz: 1800), d),
          closeTo(160.82, tol));
    });

    test('COST-231 1800 MHz metropolitano (Cm = 3 dB)', () {
      expect(
          pathLoss(
              PropagationModel.cost231Hata,
              const PropagationParams(
                  frequencyMhz: 1800, environment: Environment.metropolitano),
              d),
          closeTo(163.82, tol));
    });

    test('COST-231 1800 MHz, ciudad grande', () {
      expect(
          pathLoss(
              PropagationModel.cost231Hata,
              const PropagationParams(
                  frequencyMhz: 1800, citySize: CitySize.grande),
              d),
          closeTo(160.86, tol));
    });
  });

  group('Robustez', () {
    test('La celda del transmisor (d = 0) da un valor finito', () {
      expect(pathLoss(PropagationModel.freeSpace,
              const PropagationParams(frequencyMhz: 900), 0)
          .isFinite, isTrue);
    });

    test('La cobertura genera celdas y RSSI ordenados', () {
      final r = computeCoverage(
        txLat: -0.18,
        txLon: -78.48,
        radiusKm: 2,
        txPowerDbm: 20,
        txGainDbi: 3,
        rxGainDbi: 4,
        model: PropagationModel.logDistance,
        params: const PropagationParams(frequencyMhz: 2400),
      );
      expect(r.cells, isNotEmpty);
      expect(r.maxRssi, greaterThanOrEqualTo(r.minRssi));
    });
  });
}
