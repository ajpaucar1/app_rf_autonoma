// test/widget_test.dart
// Validación: la app debe dar los mismos resultados que la PaaS
// (propagation_service.py y link_budget_service.py). Valores de
// referencia calculados con las fórmulas de la PaaS.

import 'package:flutter_test/flutter_test.dart';
import 'package:app_rf_autonoma/propagation.dart';

void main() {
  const d = 5.0;
  const tol = 0.01;

  group('Paridad con la PaaS - propagación', () {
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

  group('Paridad con la PaaS - balance de enlace (Sigfox, 5 km)', () {
    const sigfox = PropagationParams(frequencyMhz: 902);
    const link = LinkParams(
      txPowerDbm: 22,
      txGainDbi: 3,
      rxGainDbi: 3,
      sensitivityDbm: -126,
      requiredMarginDb: 10,
    );

    test('Free Space: Excelente', () {
      final b = linkBudget(PropagationModel.freeSpace, sigfox, link, d);
      expect(b.eirpDbm, closeTo(25.00, tol));
      expect(b.pathLossDb, closeTo(105.52, tol));
      expect(b.receivedPowerDbm, closeTo(-77.52, tol));
      expect(b.fadeMarginDb, closeTo(48.48, tol));
      expect(b.maxPathLossDb, closeTo(144.00, tol));
      expect(b.status, LinkStatus.excelente);
    });

    test('Okumura-Hata: Crítico', () {
      final b = linkBudget(PropagationModel.okumuraHata, sigfox, link, d);
      expect(b.pathLossDb, closeTo(151.05, tol));
      expect(b.receivedPowerDbm, closeTo(-123.05, tol));
      expect(b.fadeMarginDb, closeTo(2.95, tol));
      expect(b.budgetMarginDb, closeTo(-7.05, tol));
      expect(b.status, LinkStatus.critico);
    });

    test('Clasificación del enlace (classify_link)', () {
      expect(classifyLink(-0.1, 10), LinkStatus.noViable);
      expect(classifyLink(0, 10), LinkStatus.critico);
      expect(classifyLink(9.9, 10), LinkStatus.critico);
      expect(classifyLink(10, 10), LinkStatus.viable);
      expect(classifyLink(19.9, 10), LinkStatus.viable);
      expect(classifyLink(20, 10), LinkStatus.excelente);
    });
  });

  group('Catálogo de tecnologías de la PaaS', () {
    test('Contiene las 15 tecnologías', () {
      expect(kTechCatalog.length, 15);
    });

    test('LTE 1800 usa 17 dBi y -98 dBm', () {
      final t = findTechnology('LTE 1800')!;
      expect(t.txGainDbi, 17);
      expect(t.sensitivityDbm, -98);
    });

    test('Aviso si la frecuencia sale del rango de Sigfox', () {
      final w = techWarnings('Sigfox',
          frequencyMhz: 950,
          txPowerDbm: 22,
          txHeightM: 30,
          rxHeightM: 1.5,
          txGainDbi: 3,
          rxGainDbi: 3);
      expect(w.length, 1);
    });
  });

  group('Validación de entradas (mismas reglas que la PaaS)', () {
    List<String> check({
      double? f = 900,
      double? radius = 5,
      double? loss = 0,
      double? margin = 10,
      double? hb = 30,
    }) =>
        inputErrors(
          frequencyMhz: f,
          txPowerDbm: 22,
          txGainDbi: 3,
          rxGainDbi: 3,
          radiusKm: radius,
          sensitivityDbm: -126,
          requiredMarginDb: margin,
          txLossesDb: loss,
          rxLossesDb: 0,
          additionalLossesDb: 0,
          txHeightM: hb,
        );

    test('Datos válidos: sin errores', () {
      expect(check(), isEmpty);
    });

    test('Rechaza frecuencia 0 o negativa', () {
      expect(check(f: 0), isNotEmpty);
      expect(check(f: -900), isNotEmpty);
    });

    test('Rechaza texto no numérico', () {
      expect(check(f: null), isNotEmpty);
    });

    test('Rechaza pérdidas y margen negativos', () {
      expect(check(loss: -1), isNotEmpty);
      expect(check(margin: -5), isNotEmpty);
    });

    test('Rechaza altura 0 y radio fuera de rango', () {
      expect(check(hb: 0), isNotEmpty);
      expect(check(radius: 0), isNotEmpty);
      expect(check(radius: 80), isNotEmpty);
    });
  });

  group('Robustez', () {
    test('La celda del transmisor (d = 0) da un valor finito', () {
      expect(pathLoss(PropagationModel.freeSpace,
              const PropagationParams(frequencyMhz: 900), 0)
          .isFinite, isTrue);
    });

    test('La cobertura clasifica todas las celdas', () {
      final r = computeCoverage(
        txLat: -0.18,
        txLon: -78.48,
        radiusKm: 2,
        model: PropagationModel.logDistance,
        params: const PropagationParams(frequencyMhz: 2400),
        link: const LinkParams(
            txPowerDbm: 20, txGainDbi: 3, rxGainDbi: 3, sensitivityDbm: -90),
      );
      expect(r.cells, isNotEmpty);
      expect(r.maxRssi, greaterThanOrEqualTo(r.minRssi));
      final sum = r.statusCounts.values.fold<int>(0, (a, b) => a + b);
      expect(sum, r.cells.length);
      expect(r.usefulPct, inInclusiveRange(0, 100));
    });
  });
}
