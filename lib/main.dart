// lib/main.dart
import 'dart:io' show InternetAddress;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'propagation.dart';

void main() => runApp(const MyApp());

// ---------------- Utilidades ----------------

String fmtNum(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

Color rssiColor(double rssi) {
  if (rssi >= -65) return Colors.red;
  if (rssi >= -80) return Colors.orange;
  if (rssi >= -95) return Colors.yellow;
  if (rssi >= -110) return Colors.green;
  return Colors.blue;
}

Color statusColor(LinkStatus s) {
  switch (s) {
    case LinkStatus.excelente:
      return Colors.green.shade800;
    case LinkStatus.viable:
      return Colors.lightGreen;
    case LinkStatus.critico:
      return Colors.orange;
    case LinkStatus.noViable:
      return Colors.red;
  }
}

/// Configuración del estudio. Valores por defecto = perfil WiFi 2.4 GHz
/// del catálogo de la PaaS, modelo Log-Distance, radio 1 km.
class StudyConfig {
  String technology = 'WiFi 2.4 GHz';
  PropagationModel model = PropagationModel.logDistance;
  double frequencyMhz = 2400;
  double txPowerDbm = 20;
  double txGainDbi = 3;
  double rxGainDbi = 3;
  double radiusKm = 1.0;
  double exponent = 3.0;
  double txHeightM = 3;
  double rxHeightM = 1.5;
  Environment environment = Environment.urbano;
  CitySize citySize = CitySize.mediana;
  // Balance de enlace
  double sensitivityDbm = -90;
  double requiredMarginDb = 10;
  double txLossesDb = 0;
  double rxLossesDb = 0;
  double additionalLossesDb = 0;

  StudyConfig();

  StudyConfig clone() => StudyConfig()
    ..technology = technology
    ..model = model
    ..frequencyMhz = frequencyMhz
    ..txPowerDbm = txPowerDbm
    ..txGainDbi = txGainDbi
    ..rxGainDbi = rxGainDbi
    ..radiusKm = radiusKm
    ..exponent = exponent
    ..txHeightM = txHeightM
    ..rxHeightM = rxHeightM
    ..environment = environment
    ..citySize = citySize
    ..sensitivityDbm = sensitivityDbm
    ..requiredMarginDb = requiredMarginDb
    ..txLossesDb = txLossesDb
    ..rxLossesDb = rxLossesDb
    ..additionalLossesDb = additionalLossesDb;

  PropagationParams toParams() => PropagationParams(
        frequencyMhz: frequencyMhz,
        txHeightM: txHeightM,
        rxHeightM: rxHeightM,
        environment: environment,
        citySize: citySize,
        pathLossExponent: exponent,
      );

  LinkParams toLink() => LinkParams(
        txPowerDbm: txPowerDbm,
        txGainDbi: txGainDbi,
        rxGainDbi: rxGainDbi,
        txLossesDb: txLossesDb,
        rxLossesDb: rxLossesDb,
        additionalLossesDb: additionalLossesDb,
        sensitivityDbm: sensitivityDbm,
        requiredMarginDb: requiredMarginDb,
      );

  /// Avisos del modelo de propagación + avisos de la tecnología.
  List<String> warnings() => [
        ...rangeWarnings(model, toParams(), radiusKm),
        ...techWarnings(
          technology,
          frequencyMhz: frequencyMhz,
          txPowerDbm: txPowerDbm,
          txHeightM: txHeightM,
          rxHeightM: rxHeightM,
          txGainDbi: txGainDbi,
          rxGainDbi: rxGainDbi,
        ),
      ];
}

// ---------------- App ----------------

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Planificador Radioeléctrico Móvil',
      theme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        useMaterial3: true,
      ),
      home: const CoberturaRFScreen(),
    );
  }
}

class CoberturaRFScreen extends StatefulWidget {
  const CoberturaRFScreen({super.key});

  @override
  State<CoberturaRFScreen> createState() => _CoberturaRFScreenState();
}

class _CoberturaRFScreenState extends State<CoberturaRFScreen> {
  LatLng _tx = const LatLng(-0.176774, -78.485212);
  StudyConfig _cfg = StudyConfig();
  CoverageResult? _result;
  bool _byStatus = true; // colorear por estado del enlace (true) o por RSSI
  double? _calcMs; // tiempo real de cálculo en el dispositivo
  DateTime? _calcAt; // momento del último cálculo
  bool? _online; // null = aún no comprobado

  @override
  void initState() {
    super.initState();
    _checkConnection();
  }

  /// Comprueba si hay Internet (necesario solo para el mapa base).
  /// El cálculo de cobertura no depende de esto.
  Future<void> _checkConnection() async {
    bool ok;
    try {
      final r = await InternetAddress.lookup('tile.openstreetmap.org')
          .timeout(const Duration(seconds: 3));
      ok = r.isNotEmpty && r.first.rawAddress.isNotEmpty;
    } catch (_) {
      ok = false;
    }
    if (mounted) setState(() => _online = ok);
  }

  void _calculate() {
    _checkConnection();
    final sw = Stopwatch()..start();
    final r = computeCoverage(
      txLat: _tx.latitude,
      txLon: _tx.longitude,
      radiusKm: _cfg.radiusKm,
      model: _cfg.model,
      params: _cfg.toParams(),
      link: _cfg.toLink(),
    );
    sw.stop();
    setState(() {
      _result = r;
      _calcMs = sw.elapsedMicroseconds / 1000.0;
      _calcAt = DateTime.now();
    });
  }

  List<CircleMarker> _buildCircles() {
    final r = _result;
    if (r == null) return const [];
    return r.cells
        .map((c) => CircleMarker(
              point: LatLng(c.lat, c.lon),
              radius: r.cellRadiusM,
              useRadiusInMeter: true,
              color: (_byStatus ? statusColor(c.status) : rssiColor(c.rssiDbm))
                  .withAlpha(150),
            ))
        .toList();
  }

  Future<void> _openConfig() async {
    final updated = await showModalBottomSheet<StudyConfig>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ConfigSheet(initial: _cfg.clone()),
    );
    if (updated != null) {
      setState(() => _cfg = updated);
      _calculate();
    }
  }

  // ---------------- Exportar PDF con datos reales ----------------
  String _fmtDate(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} '
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  Future<void> _exportPdf() async {
    final r = _result;
    final calcMs = _calcMs;
    final calcAt = _calcAt;
    final online = _online;
    final now = DateTime.now();
    final pdf = pw.Document();
    final warnings = _cfg.warnings();
    final link = _cfg.toLink();
    final isHata = _cfg.model == PropagationModel.okumuraHata ||
        _cfg.model == PropagationModel.cost231Hata;

    const cellStyle = pw.TextStyle(fontSize: 10);
    final headerStyle =
        pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold);
    final border = pw.TableBorder.all(color: PdfColors.grey400, width: 0.5);

    pw.Widget section(String title) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
          child: pw.Text(title,
              style: pw.TextStyle(
                  fontSize: 13,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.blue900)),
        );

    pw.Widget table(List<List<String>> rows) => pw.Table.fromTextArray(
          border: border,
          cellStyle: cellStyle,
          headerStyle: headerStyle,
          data: rows,
        );

    // 1. Datos generales
    final generalRows = <List<String>>[
      ['Campo', 'Valor'],
      ['Fecha del informe', _fmtDate(now)],
      [
        'Ubicación del transmisor',
        'Lat ${_tx.latitude.toStringAsFixed(5)}, '
            'Lon ${_tx.longitude.toStringAsFixed(5)}'
      ],
      ['Ejecución del cálculo', 'Local en el dispositivo (sin servidor)'],
      [
        'Conexión a Internet (última comprobación)',
        online == null
            ? 'No comprobada'
            : (online ? 'Disponible' : 'Sin conexión')
      ],
    ];

    // 2. Parámetros realmente usados
    final paramRows = <List<String>>[
      ['Parámetro', 'Valor'],
      ['Tecnología', _cfg.technology],
      ['Modelo de propagación', _cfg.model.label],
      ['Frecuencia', '${fmtNum(_cfg.frequencyMhz)} MHz'],
      ['Potencia Tx', '${fmtNum(_cfg.txPowerDbm)} dBm'],
      ['Ganancia Tx', '${fmtNum(_cfg.txGainDbi)} dBi'],
      ['Ganancia Rx', '${fmtNum(_cfg.rxGainDbi)} dBi'],
      ['Pérdidas Tx / Rx / adicionales',
        '${fmtNum(_cfg.txLossesDb)} / ${fmtNum(_cfg.rxLossesDb)} / ${fmtNum(_cfg.additionalLossesDb)} dB'],
      ['Sensibilidad del receptor', '${fmtNum(_cfg.sensitivityDbm)} dBm'],
      ['Margen requerido', '${fmtNum(_cfg.requiredMarginDb)} dB'],
      ['Radio de estudio', '${fmtNum(_cfg.radiusKm)} km'],
      if (_cfg.model == PropagationModel.logDistance)
        ['Exponente de pérdida n', fmtNum(_cfg.exponent)],
      if (isHata) ...[
        ['Altura Tx', '${fmtNum(_cfg.txHeightM)} m'],
        ['Altura Rx', '${fmtNum(_cfg.rxHeightM)} m'],
        ['Entorno', _cfg.environment.label],
        ['Tamaño de ciudad', _cfg.citySize.label],
      ],
    ];

    // 3. Balance de enlace (independiente de la distancia)
    final budgetRows = <List<String>>[
      ['Magnitud', 'Valor'],
      ['PIRE', '${link.eirpDbm.toStringAsFixed(2)} dBm'],
      ['Pérdida máxima admisible (PLmax)',
        '${link.maxPathLossDb.toStringAsFixed(2)} dB'],
    ];

    // 4-6. Resultados y distribuciones, calculados a partir de las celdas
    final total = r?.cells.length ?? 0;
    final counts = List<int>.filled(5, 0);
    if (r != null) {
      for (final c in r.cells) {
        final v = c.rssiDbm;
        final i = v >= -65
            ? 0
            : v >= -80
                ? 1
                : v >= -95
                    ? 2
                    : v >= -110
                        ? 3
                        : 4;
        counts[i]++;
      }
    }
    const bands = [
      '>= -65 dBm',
      '-65 a -80 dBm',
      '-80 a -95 dBm',
      '-95 a -110 dBm',
      '< -110 dBm',
    ];
    String pct(int n) =>
        total > 0 ? (n * 100 / total).toStringAsFixed(1) : '0.0';

    final resultRows = r == null
        ? <List<String>>[]
        : <List<String>>[
            ['Resultado', 'Valor'],
            ['Celdas calculadas', '$total'],
            ['Radio de cada celda', '${r.cellRadiusM.toStringAsFixed(1)} m'],
            ['RSSI máximo', '${r.maxRssi.toStringAsFixed(2)} dBm'],
            ['RSSI mínimo', '${r.minRssi.toStringAsFixed(2)} dBm'],
            ['Cobertura útil (Viable + Excelente)',
              '${r.usefulPct.toStringAsFixed(1)} % de las celdas'],
            [
              'Alcance útil estimado (rejilla)',
              r.maxUsefulDistKm != null
                  ? '${r.maxUsefulDistKm!.toStringAsFixed(2)} km'
                  : 'Sin celdas útiles'
            ],
            [
              'Tiempo de cálculo en el dispositivo',
              calcMs != null ? '${calcMs.toStringAsFixed(1)} ms' : 'N/D'
            ],
            ['Fecha del cálculo', calcAt != null ? _fmtDate(calcAt) : 'N/D'],
          ];
    final statusRows = <List<String>>[
      ['Estado del enlace', 'Celdas', '% de celdas'],
      for (final s in LinkStatus.values)
        [
          s.label,
          '${r?.statusCounts[s] ?? 0}',
          pct(r?.statusCounts[s] ?? 0)
        ],
    ];
    final distRows = <List<String>>[
      ['Rango RSSI', 'Celdas', '% de celdas'],
      for (var i = 0; i < 5; i++) [bands[i], '${counts[i]}', pct(counts[i])],
    ];

    const limits = [
      'El cálculo se ejecuta íntegramente en el dispositivo con los modelos '
          'de propagación y el balance de enlace trasladados desde la PaaS; '
          'no requiere servidor.',
      'Criterio de estado (igual que la PaaS): margen < 0 dB No viable; '
          'menor que el requerido Crítico; hasta 10 dB por encima Viable; '
          'más de 10 dB por encima Excelente.',
      'El mapa base (OpenStreetMap) necesita Internet. Sin conexión, el '
          'cálculo funciona, pero no se muestra el fondo del mapa.',
      'Los modelos son empíricos: no consideran el relieve del terreno ni '
          'la línea de vista (LOS).',
      'Los perfiles de tecnología son valores de referencia del catálogo de '
          'la PaaS; no sustituyen la hoja de datos del equipo real.',
      'Este informe no incluye una captura del mapa.',
    ];

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        header: (ctx) => pw.Text(
            'Planificador Radioeléctrico Móvil - App autónoma',
            style: pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        footer: (ctx) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 10),
          child: pw.Text(
              'Generado en el dispositivo el ${_fmtDate(now)} - '
              'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
              style: pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
        ),
        build: (ctx) => [
          pw.SizedBox(height: 10),
          pw.Text('INFORME DE COBERTURA RF',
              style: pw.TextStyle(
                  fontSize: 16,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.blue900)),
          pw.SizedBox(height: 4),
          pw.Text('${_cfg.technology} - ${_cfg.model.label}',
              style: pw.TextStyle(fontSize: 12, color: PdfColors.grey800)),
          section('1. Datos generales'),
          table(generalRows),
          section('2. Parámetros del estudio'),
          table(paramRows),
          section('3. Balance de enlace'),
          table(budgetRows),
          section('4. Resultados'),
          if (r == null)
            pw.Text(
                'No se ha ejecutado el cálculo. Pulse "Calcular" antes de '
                'exportar el informe.',
                style: cellStyle)
          else ...[
            table(resultRows),
            section('5. Estado del enlace en el área de estudio'),
            table(statusRows),
            section('6. Distribución del RSSI en el área de estudio'),
            table(distRows),
          ],
          if (warnings.isNotEmpty) ...[
            section('Advertencias'),
            for (final w in warnings) pw.Bullet(text: w, style: cellStyle),
          ],
          section('Alcance y limitaciones'),
          for (final t in limits) pw.Bullet(text: t, style: cellStyle),
        ],
      ),
    );

    await Printing.layoutPdf(
      name: 'informe_cobertura_rf.pdf',
      onLayout: (format) async => pdf.save(),
    );
  }

  Widget _panel(List<String> warnings) {
    final r = _result;
    return Card(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${_cfg.technology} · ${_cfg.model.label}',
                style: const TextStyle(
                    fontWeight: FontWeight.bold, color: Colors.indigo)),
            const SizedBox(height: 2),
            Text(
                '${fmtNum(_cfg.frequencyMhz)} MHz · ${fmtNum(_cfg.txPowerDbm)} dBm · '
                'S ${fmtNum(_cfg.sensitivityDbm)} dBm · radio ${fmtNum(_cfg.radiusKm)} km',
                style: const TextStyle(fontSize: 12)),
            Text(
                'Tx: ${_tx.latitude.toStringAsFixed(5)}, ${_tx.longitude.toStringAsFixed(5)}',
                style: const TextStyle(fontSize: 11, color: Colors.grey)),
            if (r != null) ...[
              Text(
                  'Cobertura útil: ${r.usefulPct.toStringAsFixed(1)} % · '
                  'alcance ${r.maxUsefulDistKm != null ? '${r.maxUsefulDistKm!.toStringAsFixed(2)} km' : '—'} · '
                  'PLmax ${_cfg.toLink().maxPathLossDb.toStringAsFixed(1)} dB',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600)),
              Text(
                  'RSSI máx ${r.maxRssi.toStringAsFixed(1)} dBm · mín ${r.minRssi.toStringAsFixed(1)} dBm · ${r.cells.length} celdas',
                  style: const TextStyle(fontSize: 11)),
            ],
            for (final w in warnings)
              Text('⚠ $w',
                  style: const TextStyle(fontSize: 11, color: Colors.orange)),
            const SizedBox(height: 6),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Estado del enlace')),
                ButtonSegment(value: false, label: Text('RSSI')),
              ],
              selected: {_byStatus},
              onSelectionChanged: (s) => setState(() => _byStatus = s.first),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _openConfig,
                    icon: const Icon(Icons.tune),
                    label: const Text('Configurar'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _calculate,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Calcular'),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: _exportPdf,
                  icon: const Icon(Icons.picture_as_pdf),
                  color: Colors.red.shade700,
                  tooltip: 'Exportar PDF',
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text('Mapa © OpenStreetMap contributors',
                style: TextStyle(fontSize: 9, color: Colors.grey)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final warnings = _cfg.warnings();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Cobertura RF'),
        backgroundColor: const Color(0xFF3F51B5),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_input_antenna),
            tooltip: 'Configurar estudio',
            onPressed: _openConfig,
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            options: MapOptions(
              initialCenter: _tx,
              initialZoom: 14.0,
              onTap: (tapPosition, point) {
                setState(() {
                  _tx = point;
                  _result = null;
                });
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.example.app_rf_autonoma',
              ),
              CircleLayer(circles: _buildCircles()),
              MarkerLayer(
                markers: [
                  Marker(
                    point: _tx,
                    width: 45,
                    height: 45,
                    child: const Icon(Icons.location_on,
                        color: Colors.blueAccent, size: 42),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            top: 8,
            left: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(220),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text('Toca el mapa para ubicar el transmisor',
                  style: TextStyle(fontSize: 11)),
            ),
          ),
          if (_online == false)
            Positioned(
              top: 36,
              left: 8,
              right: 150,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.red.shade700.withAlpha(235),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                    'Sin conexión: el cálculo funciona en el dispositivo; '
                    'el fondo del mapa puede no cargar.',
                    style: TextStyle(fontSize: 11, color: Colors.white)),
              ),
            ),
          if (_result != null)
            Positioned(
                top: 8, right: 8, child: _Legend(byStatus: _byStatus)),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: SafeArea(child: _panel(warnings)),
          ),
        ],
      ),
    );
  }
}

// ---------------- Leyenda ----------------

class _Legend extends StatelessWidget {
  final bool byStatus;
  const _Legend({required this.byStatus});

  Widget _row(Color c, String label) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 12, height: 12, color: c),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(fontSize: 10)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha(230),
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black26)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: byStatus
            ? [
                const Text('Estado del enlace',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                const SizedBox(height: 4),
                for (final s in LinkStatus.values) _row(statusColor(s), s.label),
              ]
            : [
                const Text('RSSI (dBm)',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                const SizedBox(height: 4),
                _row(Colors.red, '≥ -65'),
                _row(Colors.orange, '-65 a -80'),
                _row(Colors.yellow, '-80 a -95'),
                _row(Colors.green, '-95 a -110'),
                _row(Colors.blue, '< -110'),
              ],
      ),
    );
  }
}

// ---------------- Hoja de configuración ----------------

class ConfigSheet extends StatefulWidget {
  final StudyConfig initial;
  const ConfigSheet({super.key, required this.initial});

  @override
  State<ConfigSheet> createState() => _ConfigSheetState();
}

class _ConfigSheetState extends State<ConfigSheet> {
  late StudyConfig cfg;
  late final TextEditingController _freq;
  late final TextEditingController _power;
  late final TextEditingController _gtx;
  late final TextEditingController _grx;
  late final TextEditingController _radius;
  late final TextEditingController _n;
  late final TextEditingController _hb;
  late final TextEditingController _hm;
  late final TextEditingController _sens;
  late final TextEditingController _mreq;
  late final TextEditingController _ltx;
  late final TextEditingController _lrx;
  late final TextEditingController _ladic;

  List<TextEditingController> get _all => [
        _freq, _power, _gtx, _grx, _radius, _n, _hb, _hm,
        _sens, _mreq, _ltx, _lrx, _ladic,
      ];

  @override
  void initState() {
    super.initState();
    cfg = widget.initial;
    _freq = TextEditingController(text: fmtNum(cfg.frequencyMhz));
    _power = TextEditingController(text: fmtNum(cfg.txPowerDbm));
    _gtx = TextEditingController(text: fmtNum(cfg.txGainDbi));
    _grx = TextEditingController(text: fmtNum(cfg.rxGainDbi));
    _radius = TextEditingController(text: fmtNum(cfg.radiusKm));
    _n = TextEditingController(text: fmtNum(cfg.exponent));
    _hb = TextEditingController(text: fmtNum(cfg.txHeightM));
    _hm = TextEditingController(text: fmtNum(cfg.rxHeightM));
    _sens = TextEditingController(text: fmtNum(cfg.sensitivityDbm));
    _mreq = TextEditingController(text: fmtNum(cfg.requiredMarginDb));
    _ltx = TextEditingController(text: fmtNum(cfg.txLossesDb));
    _lrx = TextEditingController(text: fmtNum(cfg.rxLossesDb));
    _ladic = TextEditingController(text: fmtNum(cfg.additionalLossesDb));
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> _errors = const [];

  /// Devuelve null si el texto no es un número válido.
  double? _parse(TextEditingController c) {
    final v = double.tryParse(c.text.trim().replaceAll(',', '.'));
    return (v != null && v.isFinite) ? v : null;
  }

  /// Lee los campos, valida (mismas reglas que la PaaS) y actualiza cfg
  /// solo con los valores numéricos válidos.
  void _apply() {
    final isHata = cfg.model == PropagationModel.okumuraHata ||
        cfg.model == PropagationModel.cost231Hata;
    final isLogDistance = cfg.model == PropagationModel.logDistance;

    final fq = _parse(_freq);
    final ptx = _parse(_power);
    final gt = _parse(_gtx);
    final gr = _parse(_grx);
    final rad = _parse(_radius);
    final n = _parse(_n);
    final hb = _parse(_hb);
    final hm = _parse(_hm);
    final s = _parse(_sens);
    final mr = _parse(_mreq);
    final lt = _parse(_ltx);
    final lr = _parse(_lrx);
    final la = _parse(_ladic);

    _errors = inputErrors(
      frequencyMhz: fq,
      txPowerDbm: ptx,
      txGainDbi: gt,
      rxGainDbi: gr,
      radiusKm: rad,
      sensitivityDbm: s,
      requiredMarginDb: mr,
      txLossesDb: lt,
      rxLossesDb: lr,
      additionalLossesDb: la,
      pathLossExponent: isLogDistance ? n : 3.0,
      txHeightM: isHata ? hb : 30.0,
      rxHeightM: isHata ? hm : 1.5,
    );

    if (fq != null) cfg.frequencyMhz = fq;
    if (ptx != null) cfg.txPowerDbm = ptx;
    if (gt != null) cfg.txGainDbi = gt;
    if (gr != null) cfg.rxGainDbi = gr;
    if (rad != null) cfg.radiusKm = rad;
    if (n != null) cfg.exponent = n;
    if (hb != null) cfg.txHeightM = hb;
    if (hm != null) cfg.rxHeightM = hm;
    if (s != null) cfg.sensitivityDbm = s;
    if (mr != null) cfg.requiredMarginDb = mr;
    if (lt != null) cfg.txLossesDb = lt;
    if (lr != null) cfg.rxLossesDb = lr;
    if (la != null) cfg.additionalLossesDb = la;
  }

  void _selectTech(String tech) {
    setState(() {
      cfg.technology = tech;
      final p = findTechnology(tech);
      if (p == null) return; // Personalizado: se mantienen los valores
      _freq.text = fmtNum(p.frequencyMhz);
      _power.text = fmtNum(p.txPowerDbm);
      _gtx.text = fmtNum(p.txGainDbi);
      _grx.text = fmtNum(p.rxGainDbi);
      _hb.text = fmtNum(p.txHeightM);
      _hm.text = fmtNum(p.rxHeightM);
      _sens.text = fmtNum(p.sensitivityDbm);
    });
  }

  Widget _numField(String label, TextEditingController c) => TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(
            decimal: true, signed: true),
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        onChanged: (_) => setState(() {}),
      );

  Widget _pair(String l1, TextEditingController c1, String l2,
          TextEditingController c2) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Expanded(child: _numField(l1, c1)),
            const SizedBox(width: 8),
            Expanded(child: _numField(l2, c2)),
          ],
        ),
      );

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)),
      );

  @override
  Widget build(BuildContext context) {
    _apply();
    final warnings = cfg.warnings();
    final isHata = cfg.model == PropagationModel.okumuraHata ||
        cfg.model == PropagationModel.cost231Hata;
    final techNames = [
      for (final t in kTechCatalog) t.name,
      kCustomTechnology,
    ];

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Configurar estudio y modelo RF',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            _label('Tecnología (catálogo de la PaaS)'),
            DropdownButtonFormField<String>(
              value: techNames.contains(cfg.technology)
                  ? cfg.technology
                  : kCustomTechnology,
              isExpanded: true,
              decoration: const InputDecoration(
                  border: OutlineInputBorder(), isDense: true),
              items: techNames
                  .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                  .toList(),
              onChanged: (v) {
                if (v != null) _selectTech(v);
              },
            ),
            _label('Modelo de propagación'),
            DropdownButtonFormField<PropagationModel>(
              value: cfg.model,
              isExpanded: true,
              decoration: const InputDecoration(
                  border: OutlineInputBorder(), isDense: true),
              items: PropagationModel.values
                  .map((m) => DropdownMenuItem(value: m, child: Text(m.label)))
                  .toList(),
              onChanged: (v) => setState(() => cfg.model = v!),
            ),
            const SizedBox(height: 10),
            if (cfg.model == PropagationModel.freeSpace)
              const Text(
                  'Ideal para enlaces con línea de vista (LOS). Solo usa frecuencia y distancia.',
                  style: TextStyle(fontSize: 11, color: Colors.grey)),
            if (cfg.model == PropagationModel.logDistance) ...[
              const Text(
                  'Modelo empírico: requiere el exponente de pérdida n según el entorno (típico 2.7 a 4.0).',
                  style: TextStyle(fontSize: 11, color: Colors.grey)),
              const SizedBox(height: 8),
              _numField('Exponente de pérdida n', _n),
            ],
            if (isHata) ...[
              _pair('Altura Tx (m)', _hb, 'Altura Rx (m)', _hm),
              DropdownButtonFormField<Environment>(
                value: cfg.environment,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Entorno',
                    border: OutlineInputBorder(),
                    isDense: true),
                items: Environment.values
                    .map((e) => DropdownMenuItem(value: e, child: Text(e.label)))
                    .toList(),
                onChanged: (v) => setState(() => cfg.environment = v!),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<CitySize>(
                value: cfg.citySize,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Tamaño de ciudad',
                    border: OutlineInputBorder(),
                    isDense: true),
                items: CitySize.values
                    .map((c) => DropdownMenuItem(value: c, child: Text(c.label)))
                    .toList(),
                onChanged: (v) => setState(() => cfg.citySize = v!),
              ),
            ],
            for (final w in warnings)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('⚠ $w',
                    style: const TextStyle(fontSize: 11, color: Colors.orange)),
              ),
            _label('Parámetros de radio'),
            _pair('Frecuencia (MHz)', _freq, 'Potencia Tx (dBm)', _power),
            _pair('Ganancia Tx (dBi)', _gtx, 'Ganancia Rx (dBi)', _grx),
            _numField('Radio de estudio (km)', _radius),
            _label('Balance de enlace'),
            _pair('Sensibilidad Rx (dBm)', _sens, 'Margen requerido (dB)',
                _mreq),
            _pair('Pérdidas Tx (dB)', _ltx, 'Pérdidas Rx (dB)', _lrx),
            _numField('Pérdidas adicionales (dB)', _ladic),
            const SizedBox(height: 6),
            Text(
                'PIRE ${cfg.toLink().eirpDbm.toStringAsFixed(1)} dBm · '
                'PLmax ${cfg.toLink().maxPathLossDb.toStringAsFixed(1)} dB',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600)),
            for (final err in _errors)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('✖ $err',
                    style: TextStyle(
                        fontSize: 12, color: Colors.red.shade700)),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _errors.isEmpty
                        ? () => Navigator.pop(context, cfg)
                        : null,
                    child: const Text('Generar mapa'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
