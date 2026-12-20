// lib/propagation.dart
// ---------------------------------------------------------------
// Modelos de propagación, balance de enlace y cálculo de cobertura
// (Dart puro, sin Flutter). Traslado fiel de la PaaS:
//   - backend/services/propagation_service.py  (modelos)
//   - backend/services/link_budget_service.py  (balance de enlace)
//   - backend/data/rf_technologies.py          (catálogo de tecnologías)
// Distancias en km, frecuencias en MHz, alturas en m sobre el terreno.
// ---------------------------------------------------------------

import 'dart:math';

double _log10(double x) => log(x) / ln10;

String _g(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

/// Distancia mínima usada en el cálculo (1 m). La PaaS no admite d <= 0;
/// se aplica solo a la celda que coincide con el transmisor.
const double kMinDistanceKm = 0.001;

enum PropagationModel {
  freeSpace('Free Space'),
  logDistance('Log-Distance'),
  okumuraHata('Okumura-Hata'),
  cost231Hata('COST-231 Hata');

  final String label;
  const PropagationModel(this.label);
}

/// Mismos entornos que normalize_environment() de la PaaS.
enum Environment {
  urbano('Urbano'),
  metropolitano('Metropolitano'),
  suburbano('Suburbano'),
  rural('Rural');

  final String label;
  const Environment(this.label);
}

/// La PaaS solo distingue "grande" y "mediana"; "pequeña" se trata
/// como mediana (igual que normalize_city_size()).
enum CitySize {
  pequena('Pequeña'),
  mediana('Mediana'),
  grande('Grande');

  final String label;
  const CitySize(this.label);
}

class PropagationParams {
  final double frequencyMhz;
  final double txHeightM;
  final double rxHeightM;
  final Environment environment;
  final CitySize citySize;
  final double pathLossExponent;
  final double referenceDistanceKm;

  /// Si es null, Log-Distance usa la pérdida de espacio libre a d0.
  final double? referenceLossDb;

  const PropagationParams({
    required this.frequencyMhz,
    this.txHeightM = 30.0,
    this.rxHeightM = 1.5,
    this.environment = Environment.urbano,
    this.citySize = CitySize.mediana,
    this.pathLossExponent = 3.0,
    this.referenceDistanceKm = 0.001,
    this.referenceLossDb,
  });
}

// ---------------- Fórmulas de propagación (idénticas a la PaaS) ----------------

/// FSPL (dB) = 32.44 + 20 log10(f_MHz) + 20 log10(d_km)
double freeSpaceLoss(double fMhz, double dKm) =>
    32.44 + 20 * _log10(fMhz) + 20 * _log10(dKm);

/// PL(d) = PL(d0) + 10 n log10(d / d0)
double logDistanceLoss(PropagationParams p, double dKm) {
  final d0 = p.referenceDistanceKm;
  final pl0 = p.referenceLossDb ?? freeSpaceLoss(p.frequencyMhz, d0);
  return pl0 + 10 * p.pathLossExponent * _log10(dKm / d0);
}

/// Corrección de antena móvil a(hm), igual que mobile_antenna_correction_db.
/// Depende solo del tamaño de ciudad.
double mobileAntennaCorrection(double fMhz, double hm, CitySize city) {
  if (city == CitySize.grande) {
    if (fMhz <= 300) {
      final x = _log10(1.54 * hm);
      return 8.29 * x * x - 1.1;
    }
    final x = _log10(11.75 * hm);
    return 3.2 * x * x - 4.97;
  }
  return (1.1 * _log10(fMhz) - 0.7) * hm - (1.56 * _log10(fMhz) - 0.8);
}

double okumuraHataLoss(PropagationParams p, double dKm) {
  final f = p.frequencyMhz;
  final hb = p.txHeightM;
  final lf = _log10(f);
  final aHm = mobileAntennaCorrection(f, p.rxHeightM, p.citySize);

  final urban = 69.55 +
      26.16 * lf -
      13.82 * _log10(hb) -
      aHm +
      (44.9 - 6.55 * _log10(hb)) * _log10(dKm);

  switch (p.environment) {
    case Environment.urbano:
    case Environment.metropolitano:
      return urban;
    case Environment.suburbano:
      final x = _log10(f / 28);
      return urban - 2 * x * x - 5.4;
    case Environment.rural:
      return urban - 4.78 * lf * lf + 18.33 * lf - 40.94;
  }
}

double cost231HataLoss(PropagationParams p, double dKm) {
  final f = p.frequencyMhz;
  final hb = p.txHeightM;
  final aHm = mobileAntennaCorrection(f, p.rxHeightM, p.citySize);
  // Cm = 3 dB solo en entorno metropolitano (igual que la PaaS).
  final cm = p.environment == Environment.metropolitano ? 3.0 : 0.0;
  return 46.3 +
      33.9 * _log10(f) -
      13.82 * _log10(hb) -
      aHm +
      (44.9 - 6.55 * _log10(hb)) * _log10(dKm) +
      cm;
}

/// Pérdida de trayecto (dB) según el modelo elegido.
double pathLoss(PropagationModel model, PropagationParams p, double dKm) {
  final d = dKm < kMinDistanceKm ? kMinDistanceKm : dKm;
  switch (model) {
    case PropagationModel.freeSpace:
      return freeSpaceLoss(p.frequencyMhz, d);
    case PropagationModel.logDistance:
      return logDistanceLoss(p, d);
    case PropagationModel.okumuraHata:
      return okumuraHataLoss(p, d);
    case PropagationModel.cost231Hata:
      return cost231HataLoss(p, d);
  }
}

/// Avisos de rango de validez nominal (mismos rangos que la PaaS).
List<String> rangeWarnings(
  PropagationModel model,
  PropagationParams p,
  double radiusKm,
) {
  final out = <String>[];
  if (model == PropagationModel.okumuraHata) {
    if (p.frequencyMhz < 150 || p.frequencyMhz > 1500) {
      out.add('Okumura-Hata es válido de 150 a 1500 MHz (usas ${p.frequencyMhz.toStringAsFixed(0)}).');
    }
  } else if (model == PropagationModel.cost231Hata) {
    if (p.frequencyMhz < 1500 || p.frequencyMhz > 2000) {
      out.add('COST-231 es válido de 1500 a 2000 MHz (usas ${p.frequencyMhz.toStringAsFixed(0)}).');
    }
    if (p.environment == Environment.rural) {
      out.add('COST-231 está orientado a entornos urbanos/suburbanos; el resultado rural es una extrapolación.');
    }
  } else {
    return out;
  }
  if (p.txHeightM < 30 || p.txHeightM > 200) {
    out.add('Altura Tx fuera de 30–200 m.');
  }
  if (p.rxHeightM < 1 || p.rxHeightM > 10) {
    out.add('Altura Rx fuera de 1–10 m.');
  }
  if (radiusKm < 1) {
    out.add('Radio < 1 km: el modelo es válido de 1 a 20 km.');
  } else if (radiusKm > 20) {
    out.add('Radio > 20 km: fuera del rango del modelo.');
  } else {
    out.add('Las celdas a menos de 1 km quedan fuera del rango nominal (1–20 km).');
  }
  return out;
}

// ---------------- Balance de enlace (igual que link_budget_service.py) ----------------

enum LinkStatus {
  excelente('Excelente'),
  viable('Viable'),
  critico('Crítico'),
  noViable('No viable');

  final String label;
  const LinkStatus(this.label);
}

/// Misma clasificación que classify_link() de la PaaS.
LinkStatus classifyLink(double fadeMarginDb, double requiredMarginDb) {
  if (fadeMarginDb < 0) return LinkStatus.noViable;
  if (fadeMarginDb < requiredMarginDb) return LinkStatus.critico;
  if (fadeMarginDb < requiredMarginDb + 10) return LinkStatus.viable;
  return LinkStatus.excelente;
}

/// Parámetros del balance de enlace (potencias en dBm, ganancias en dBi,
/// pérdidas y márgenes en dB).
class LinkParams {
  final double txPowerDbm;
  final double txGainDbi;
  final double rxGainDbi;
  final double txLossesDb;
  final double rxLossesDb;
  final double additionalLossesDb;
  final double sensitivityDbm;
  final double requiredMarginDb;

  const LinkParams({
    required this.txPowerDbm,
    this.txGainDbi = 0,
    this.rxGainDbi = 0,
    this.txLossesDb = 0,
    this.rxLossesDb = 0,
    this.additionalLossesDb = 0,
    required this.sensitivityDbm,
    this.requiredMarginDb = 10,
  });

  /// PIRE = Ptx + Gtx - Ltx
  double get eirpDbm => txPowerDbm + txGainDbi - txLossesDb;

  /// PLmax = Ptx + Gtx - Ltx + Grx - Lrx - Ladic - S - Mreq
  double get maxPathLossDb =>
      eirpDbm +
      rxGainDbi -
      rxLossesDb -
      additionalLossesDb -
      sensitivityDbm -
      requiredMarginDb;

  /// Prx = PIRE - PL - Ladic + Grx - Lrx
  double receivedPowerDbm(double pathLossDb) =>
      eirpDbm - pathLossDb - additionalLossesDb + rxGainDbi - rxLossesDb;
}

class LinkBudget {
  final double eirpDbm;
  final double pathLossDb;
  final double receivedPowerDbm;
  final double fadeMarginDb;
  final double budgetMarginDb;
  final double maxPathLossDb;
  final LinkStatus status;

  const LinkBudget({
    required this.eirpDbm,
    required this.pathLossDb,
    required this.receivedPowerDbm,
    required this.fadeMarginDb,
    required this.budgetMarginDb,
    required this.maxPathLossDb,
    required this.status,
  });
}

/// Balance de enlace completo a una distancia dada.
LinkBudget linkBudget(
  PropagationModel model,
  PropagationParams p,
  LinkParams link,
  double dKm,
) {
  final pl = pathLoss(model, p, dKm);
  final prx = link.receivedPowerDbm(pl);
  final margin = prx - link.sensitivityDbm;
  return LinkBudget(
    eirpDbm: link.eirpDbm,
    pathLossDb: pl,
    receivedPowerDbm: prx,
    fadeMarginDb: margin,
    budgetMarginDb: margin - link.requiredMarginDb,
    maxPathLossDb: link.maxPathLossDb,
    status: classifyLink(margin, link.requiredMarginDb),
  );
}

// ---------------- Catálogo de tecnologías (rf_technologies.py) ----------------

class TechPreset {
  final String name;
  final double frequencyMhz;
  final double txPowerDbm;
  final double txHeightM;
  final double rxHeightM;
  final double txGainDbi;
  final double rxGainDbi;
  final double sensitivityDbm;

  /// Rangos recomendados [mín, máx].
  final List<double> frequencyRange;
  final List<double> txPowerRange;
  final List<double> txHeightRange;
  final List<double> rxHeightRange;
  final List<double> txGainRange;
  final List<double> rxGainRange;

  const TechPreset({
    required this.name,
    required this.frequencyMhz,
    required this.txPowerDbm,
    required this.txHeightM,
    required this.rxHeightM,
    required this.txGainDbi,
    required this.rxGainDbi,
    required this.sensitivityDbm,
    required this.frequencyRange,
    required this.txPowerRange,
    required this.txHeightRange,
    required this.rxHeightRange,
    required this.txGainRange,
    required this.rxGainRange,
  });
}

const String kCustomTechnology = 'Personalizado';

/// Valores de referencia del catálogo de la PaaS (material del Grupo 4).
const List<TechPreset> kTechCatalog = [
  TechPreset(name: 'Sigfox', frequencyMhz: 902, txPowerDbm: 22, txHeightM: 30, rxHeightM: 1.5, txGainDbi: 3, rxGainDbi: 3, sensitivityDbm: -126,
      frequencyRange: [902, 928], txPowerRange: [2, 22], txHeightRange: [3, 80], rxHeightRange: [0.5, 5], txGainRange: [0, 8], rxGainRange: [0, 8]),
  TechPreset(name: 'LoRaWAN', frequencyMhz: 915, txPowerDbm: 20, txHeightM: 25, rxHeightM: 1.5, txGainDbi: 2, rxGainDbi: 2, sensitivityDbm: -137,
      frequencyRange: [902, 928], txPowerRange: [2, 30], txHeightRange: [3, 80], rxHeightRange: [0.5, 5], txGainRange: [0, 10], rxGainRange: [0, 10]),
  TechPreset(name: 'LTE-M', frequencyMhz: 700, txPowerDbm: 23, txHeightM: 35, rxHeightM: 1.5, txGainDbi: 0, rxGainDbi: 0, sensitivityDbm: -100,
      frequencyRange: [698, 806], txPowerRange: [20, 30], txHeightRange: [15, 60], rxHeightRange: [1, 5], txGainRange: [0, 18], rxGainRange: [0, 5]),
  TechPreset(name: 'NB-IoT', frequencyMhz: 900, txPowerDbm: 23, txHeightM: 35, rxHeightM: 1.5, txGainDbi: 0, rxGainDbi: 0, sensitivityDbm: -129,
      frequencyRange: [850, 960], txPowerRange: [20, 30], txHeightRange: [15, 60], rxHeightRange: [1, 5], txGainRange: [0, 18], rxGainRange: [0, 5]),
  TechPreset(name: 'LTE 1800', frequencyMhz: 1800, txPowerDbm: 43, txHeightM: 40, rxHeightM: 1.5, txGainDbi: 17, rxGainDbi: 0, sensitivityDbm: -98,
      frequencyRange: [1710, 1880], txPowerRange: [30, 46], txHeightRange: [20, 80], rxHeightRange: [1, 5], txGainRange: [10, 20], rxGainRange: [0, 5]),
  TechPreset(name: '5G NR', frequencyMhz: 3500, txPowerDbm: 46, txHeightM: 35, rxHeightM: 1.5, txGainDbi: 18, rxGainDbi: 0, sensitivityDbm: -95,
      frequencyRange: [3300, 3800], txPowerRange: [30, 46], txHeightRange: [15, 60], rxHeightRange: [1, 5], txGainRange: [10, 22], rxGainRange: [0, 5]),
  TechPreset(name: 'WiMAX fijo', frequencyMhz: 3500, txPowerDbm: 30, txHeightM: 30, rxHeightM: 10, txGainDbi: 15, rxGainDbi: 15, sensitivityDbm: -90,
      frequencyRange: [3400, 3600], txPowerRange: [20, 36], txHeightRange: [10, 60], rxHeightRange: [2, 30], txGainRange: [10, 20], rxGainRange: [10, 20]),
  TechPreset(name: 'WiMAX móvil', frequencyMhz: 2500, txPowerDbm: 30, txHeightM: 30, rxHeightM: 1.5, txGainDbi: 12, rxGainDbi: 12, sensitivityDbm: -92,
      frequencyRange: [2496, 2690], txPowerRange: [20, 36], txHeightRange: [10, 60], rxHeightRange: [1, 5], txGainRange: [8, 18], rxGainRange: [0, 8]),
  TechPreset(name: 'Microondas Punto a Punto', frequencyMhz: 11000, txPowerDbm: 27, txHeightM: 45, rxHeightM: 45, txGainDbi: 30, rxGainDbi: 30, sensitivityDbm: -80,
      frequencyRange: [10000, 13000], txPowerRange: [20, 33], txHeightRange: [20, 100], rxHeightRange: [20, 100], txGainRange: [20, 40], rxGainRange: [20, 40]),
  TechPreset(name: 'WiFi 2.4 GHz', frequencyMhz: 2400, txPowerDbm: 20, txHeightM: 3, rxHeightM: 1.5, txGainDbi: 3, rxGainDbi: 3, sensitivityDbm: -90,
      frequencyRange: [2400, 2483], txPowerRange: [5, 30], txHeightRange: [1, 15], rxHeightRange: [1, 5], txGainRange: [0, 10], rxGainRange: [0, 10]),
  TechPreset(name: 'WiFi 5 GHz', frequencyMhz: 5200, txPowerDbm: 23, txHeightM: 3, rxHeightM: 1.5, txGainDbi: 4, rxGainDbi: 4, sensitivityDbm: -88,
      frequencyRange: [5150, 5820], txPowerRange: [5, 30], txHeightRange: [1, 15], rxHeightRange: [1, 5], txGainRange: [0, 10], rxGainRange: [0, 10]),
  TechPreset(name: 'WiFi 6E', frequencyMhz: 6000, txPowerDbm: 24, txHeightM: 3, rxHeightM: 1.5, txGainDbi: 5, rxGainDbi: 5, sensitivityDbm: -86,
      frequencyRange: [5925, 7125], txPowerRange: [5, 30], txHeightRange: [1, 15], rxHeightRange: [1, 5], txGainRange: [0, 10], rxGainRange: [0, 10]),
  TechPreset(name: 'Bluetooth LE', frequencyMhz: 2402, txPowerDbm: 10, txHeightM: 1.5, rxHeightM: 1.5, txGainDbi: 2, rxGainDbi: 2, sensitivityDbm: -90,
      frequencyRange: [2400, 2483], txPowerRange: [-20, 20], txHeightRange: [1, 3], rxHeightRange: [1, 3], txGainRange: [0, 5], rxGainRange: [0, 5]),
  TechPreset(name: 'ZigBee', frequencyMhz: 2405, txPowerDbm: 20, txHeightM: 1.5, rxHeightM: 1.5, txGainDbi: 2, rxGainDbi: 2, sensitivityDbm: -100,
      frequencyRange: [2400, 2483], txPowerRange: [0, 20], txHeightRange: [1, 3], rxHeightRange: [1, 3], txGainRange: [0, 5], rxGainRange: [0, 5]),
  TechPreset(name: 'UWB', frequencyMhz: 6500, txPowerDbm: -14, txHeightM: 1.5, rxHeightM: 1.5, txGainDbi: 0, rxGainDbi: 0, sensitivityDbm: -85,
      frequencyRange: [3100, 10600], txPowerRange: [-41, 0], txHeightRange: [1, 3], rxHeightRange: [1, 3], txGainRange: [0, 3], rxGainRange: [0, 3]),
];

TechPreset? findTechnology(String name) {
  for (final t in kTechCatalog) {
    if (t.name == name) return t;
  }
  return null;
}

/// Avisos cuando un parámetro sale del rango de la tecnología
/// (igual que validate_technology_parameters(); no bloquea el cálculo).
List<String> techWarnings(
  String technology, {
  required double frequencyMhz,
  required double txPowerDbm,
  required double txHeightM,
  required double rxHeightM,
  required double txGainDbi,
  required double rxGainDbi,
}) {
  final t = findTechnology(technology);
  if (t == null) return const [];
  final out = <String>[];
  void check(String label, double v, List<double> r) {
    if (v < r[0] || v > r[1]) {
      out.add('$label=${_g(v)} está fuera del rango [${_g(r[0])}, ${_g(r[1])}] recomendado para ${t.name}.');
    }
  }

  check('frecuencia', frequencyMhz, t.frequencyRange);
  check('potencia Tx', txPowerDbm, t.txPowerRange);
  check('altura Tx', txHeightM, t.txHeightRange);
  check('altura Rx', rxHeightM, t.rxHeightRange);
  check('ganancia Tx', txGainDbi, t.txGainRange);
  check('ganancia Rx', rxGainDbi, t.rxGainRange);
  return out;
}

// ---------------- Validación de entradas ----------------

/// Errores que impiden calcular (mismas reglas que la PaaS: frecuencia,
/// distancia, alturas y exponente > 0; pérdidas y margen >= 0).
/// Un valor null significa que el texto introducido no es un número.
List<String> inputErrors({
  required double? frequencyMhz,
  required double? txPowerDbm,
  required double? txGainDbi,
  required double? rxGainDbi,
  required double? radiusKm,
  required double? sensitivityDbm,
  required double? requiredMarginDb,
  required double? txLossesDb,
  required double? rxLossesDb,
  required double? additionalLossesDb,
  double? pathLossExponent = 3.0,
  double? txHeightM = 30.0,
  double? rxHeightM = 1.5,
  double maxRadiusKm = 50.0,
}) {
  final e = <String>[];
  bool isNumber(double? v, String name) {
    if (v == null || !v.isFinite) {
      e.add('$name debe ser un número.');
      return false;
    }
    return true;
  }

  void positive(double? v, String name) {
    if (isNumber(v, name) && v! <= 0) e.add('$name debe ser mayor que cero.');
  }

  void nonNegative(double? v, String name) {
    if (isNumber(v, name) && v! < 0) e.add('$name no puede ser negativo.');
  }

  positive(frequencyMhz, 'La frecuencia');
  positive(radiusKm, 'El radio de estudio');
  if (radiusKm != null && radiusKm.isFinite && radiusKm > maxRadiusKm) {
    e.add('El radio de estudio no puede superar ${_g(maxRadiusKm)} km.');
  }
  isNumber(txPowerDbm, 'La potencia Tx');
  isNumber(txGainDbi, 'La ganancia Tx');
  isNumber(rxGainDbi, 'La ganancia Rx');
  isNumber(sensitivityDbm, 'La sensibilidad');
  nonNegative(requiredMarginDb, 'El margen requerido');
  nonNegative(txLossesDb, 'Las pérdidas Tx');
  nonNegative(rxLossesDb, 'Las pérdidas Rx');
  nonNegative(additionalLossesDb, 'Las pérdidas adicionales');
  positive(pathLossExponent, 'El exponente n');
  positive(txHeightM, 'La altura Tx');
  positive(rxHeightM, 'La altura Rx');
  return e;
}

// ---------------- Cobertura ----------------

class CoverageCell {
  final double lat;
  final double lon;
  final double distKm;
  final double rssiDbm;
  final double marginDb;
  final LinkStatus status;
  const CoverageCell(
      this.lat, this.lon, this.distKm, this.rssiDbm, this.marginDb, this.status);
}

class CoverageResult {
  final List<CoverageCell> cells;
  final double maxRssi;
  final double minRssi;

  /// Radio (m) de cada círculo para que las celdas se solapen sin huecos.
  final double cellRadiusM;

  /// Número de celdas en cada estado del enlace.
  final Map<LinkStatus, int> statusCounts;

  /// Distancia máxima (km) de las celdas con enlace Viable o Excelente.
  final double? maxUsefulDistKm;

  const CoverageResult(this.cells, this.maxRssi, this.minRssi, this.cellRadiusM,
      this.statusCounts, this.maxUsefulDistKm);

  /// % de celdas con cobertura útil (Viable o Excelente).
  double get usefulPct {
    if (cells.isEmpty) return 0;
    final ok = (statusCounts[LinkStatus.excelente] ?? 0) +
        (statusCounts[LinkStatus.viable] ?? 0);
    return ok * 100 / cells.length;
  }
}

/// Rejilla cuadrada centrada en el Tx; descarta celdas fuera del radio.
/// En cada celda: Prx (RSSI) = PIRE - PL - Ladic + Grx - Lrx, y
/// margen = Prx - sensibilidad, clasificado igual que la PaaS.
CoverageResult computeCoverage({
  required double txLat,
  required double txLon,
  required double radiusKm,
  required PropagationModel model,
  required PropagationParams params,
  required LinkParams link,
  int gridSize = 41,
}) {
  const kmPerDegLat = 111.32;
  final cosLat = max(cos(txLat * pi / 180), 1e-6);
  final kmPerDegLon = kmPerDegLat * cosLat;
  final step = 2 * radiusKm / (gridSize - 1);

  final cells = <CoverageCell>[];
  final counts = {for (final s in LinkStatus.values) s: 0};
  var maxR = double.negativeInfinity;
  var minR = double.infinity;
  double? maxUseful;

  for (var i = 0; i < gridSize; i++) {
    final dy = -radiusKm + i * step;
    for (var j = 0; j < gridSize; j++) {
      final dx = -radiusKm + j * step;
      final d = sqrt(dx * dx + dy * dy);
      if (d > radiusKm) continue;

      final loss = pathLoss(model, params, d);
      if (!loss.isFinite) continue;

      final rssi = link.receivedPowerDbm(loss);
      final margin = rssi - link.sensitivityDbm;
      final status = classifyLink(margin, link.requiredMarginDb);

      if (rssi > maxR) maxR = rssi;
      if (rssi < minR) minR = rssi;
      counts[status] = counts[status]! + 1;
      if (status == LinkStatus.excelente || status == LinkStatus.viable) {
        if (maxUseful == null || d > maxUseful) maxUseful = d;
      }

      cells.add(CoverageCell(
        txLat + dy / kmPerDegLat,
        txLon + dx / kmPerDegLon,
        d,
        rssi,
        margin,
        status,
      ));
    }
  }

  return CoverageResult(
      cells, maxR, minR, step * 1000 * 0.72, counts, maxUseful);
}
