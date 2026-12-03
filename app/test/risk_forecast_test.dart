import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_disease_app/features/advice/advice_providers.dart';
import 'package:leaf_disease_app/features/advice/widgets/risk_forecast_card.dart';
import 'package:leaf_disease_app/shared/models/advice.dart';
import 'package:leaf_disease_app/shared/models/scan_result.dart';

Map<String, dynamic> dayJson(int i, int mildew, int leaf, {double rain = 0}) {
  String level(int s) => s >= 67 ? 'high' : (s >= 34 ? 'medium' : 'low');
  const labels = ['Today', 'Tomorrow', 'Sat', 'Sun', 'Mon', 'Tue', 'Wed'];
  const weekdays = ['Thu', 'Fri', 'Sat', 'Sun', 'Mon', 'Tue', 'Wed'];
  return {
    'date': '2026-11-${(5 + i).toString().padLeft(2, '0')}',
    'label': labels[i],
    'weekday': weekdays[i],
    'powdery_mildew_risk': mildew,
    'powdery_mildew_level': level(mildew),
    'leaf_spot_risk': leaf,
    'leaf_spot_level': level(leaf),
    'rain_mm': rain,
    'rain_probability_max': rain > 0 ? 80 : 5,
    'temp_min_c': 16.0,
    'temp_max_c': 27.4,
    'humidity_mean_pct': 70,
    'spray_ok': rain == 0,
    // Leaf spot isn't on the scanned leaf, so its weather score was twice the shown one.
    'powdery_mildew_weather_risk': mildew,
    'leaf_spot_weather_risk': (leaf * 2).clamp(0, 100),
  };
}

final forecastJson = {
  'days': [
    dayJson(0, 90, 10),
    dayJson(1, 75, 20),
    dayJson(2, 40, 60, rain: 4),
    dayJson(3, 20, 95, rain: 12),
    dayJson(4, 15, 100, rain: 8),
    dayJson(5, 30, 70, rain: 2),
    dayJson(6, 55, 25),
  ],
  'trends': {
    'powdery_mildew': {
      'direction': 'falling',
      'peak_day': 'Today',
      'peak_risk': 90,
      'high_risk_days': ['Today', 'Tomorrow'],
    },
    'leaf_spot': {
      'direction': 'rising',
      'peak_day': 'Mon',
      'peak_risk': 100,
      'high_risk_days': ['Sun', 'Mon', 'Tue'],
    },
  },
  'based_on': {'powdery_mildew': 'mild', 'leaf_spot': 'none'},
};

final scan = ScanResult(
  id: 's1',
  createdAt: DateTime(2026, 11, 5),
  modelVersion: 'test',
  status: ScanStatus.ok,
  primary: const LeafCoverage(
    powderyMildewPct: 3.2,
    leafSpotPct: 0,
    healthyPct: 96.8,
    severity: {'powdery_mildew': Severity.mild, 'leaf_spot': Severity.none},
  ),
  leaves: const [],
);

final healthyScan = ScanResult(
  id: 's2',
  createdAt: DateTime(2026, 11, 5),
  modelVersion: 'test',
  status: ScanStatus.ok,
  primary: const LeafCoverage(
    powderyMildewPct: 0,
    leafSpotPct: 0,
    healthyPct: 100,
    severity: {'powdery_mildew': Severity.none, 'leaf_spot': Severity.none},
  ),
  leaves: const [],
);

Future<void> pumpCard(
  WidgetTester tester, {
  Brightness b = Brightness.light,
  ScanResult? leaf,
}) async {
  tester.view.physicalSize = const Size(360, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        riskForecastProvider.overrideWith((ref, severities) async {
          // The card asks for the forecast adjusted for this scan's severities.
          expect(severities, leafSeverityOf(leaf ?? scan));
          return RiskForecast.fromJson(forecastJson);
        }),
      ],
      child: MaterialApp(
        theme: ThemeData(colorSchemeSeed: Colors.green, brightness: b),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: RiskForecastCard(scan: leaf ?? scan),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('RiskForecast.fromJson', () {
    final f = RiskForecast.fromJson(forecastJson);
    expect(f.days, hasLength(7));
    expect(f.days[3].leafSpotLevel, Level.high);
    expect(f.days[3].sprayOk, isFalse);
    expect(f.leafSpot!.direction, TrendDirection.rising);
    expect(f.powderyMildew!.highRiskDays, ['Today', 'Tomorrow']);
    expect(f.leafAdjusted, isTrue);
    expect(f.basedOn['leaf_spot'], 'none');
    expect(f.days[3].leafSpotWeatherRisk, 100);
  });

  test('older backend without leaf fields still parses', () {
    final old = Map<String, dynamic>.from(forecastJson)..remove('based_on');
    old['days'] = [
      for (final d in forecastJson['days'] as List)
        Map<String, dynamic>.from(d as Map)
          ..remove('powdery_mildew_weather_risk')
          ..remove('leaf_spot_weather_risk'),
    ];
    final f = RiskForecast.fromJson(old);
    expect(f.leafAdjusted, isFalse);
    expect(f.days[0].powderyMildewWeatherRisk, isNull);
  });

  test('risk tips follow the rules', () {
    expect(
      riskTip(peak: Level.high, onLeaf: true, anySprayDay: true),
      contains('next good spray day'),
    );
    expect(
      riskTip(
        peak: Level.high,
        onLeaf: false,
        firstHighDay: 'Wed',
        anySprayDay: true,
      ),
      contains('protective spray before Wed'),
    );
    expect(
      riskTip(
        peak: Level.high,
        onLeaf: false,
        firstHighDay: 'Today',
        anySprayDay: true,
      ),
      endsWith('protective spray today.'),
    );
    expect(
      riskTip(peak: Level.medium, onLeaf: false, anySprayDay: true),
      contains('could allow infection'),
    );
    expect(
      riskTip(peak: Level.low, onLeaf: false, anySprayDay: true),
      'Low risk: no action needed.',
    );
  });

  testWidgets('risk card renders at phone width without overflow', (
    tester,
  ) async {
    await pumpCard(tester);
    expect(tester.takeException(), isNull);
    expect(
      find.text('Disease risk for this leaf · next 7 days'),
      findsOneWidget,
    );
    expect(
      find.text("Your local weather, adjusted for what's on this leaf."),
      findsOneWidget,
    );
    // Only the disease on the leaf (mildew) is shown: on-leaf chip, week risk, trend, tip.
    expect(find.text('On leaf: Mild'), findsOneWidget);
    expect(find.text('Not on this leaf'), findsNothing);
    expect(find.text('Leaf spot'), findsNothing);
    expect(find.text('This week: High'), findsOneWidget);
    expect(find.textContaining('Falling · peaks Today'), findsOneWidget);
    expect(find.textContaining('next good spray day'), findsOneWidget);
    expect(
      find.textContaining('Not shown: leaf spot (not found on this leaf)'),
      findsOneWidget,
    );
    // Table: mildew row only (High on 2 days); weather rows stay.
    expect(find.text('High'), findsNWidgets(2));
    expect(find.text('12 mm'), findsOneWidget);
  });

  testWidgets('healthy leaf shows no disease risk, only the weather', (
    tester,
  ) async {
    await pumpCard(tester, leaf: healthyScan);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('No disease on this leaf'), findsOneWidget);
    expect(find.textContaining('This week:'), findsNothing);
    expect(find.text('High'), findsNothing);
    expect(
      find.text('12 mm'),
      findsOneWidget,
    ); // rain / temperature / spray rows
  });

  testWidgets('risk card renders in dark mode', (tester) async {
    await pumpCard(tester, b: Brightness.dark);
    expect(tester.takeException(), isNull);
  });
}
