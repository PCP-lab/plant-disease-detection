import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/api_client.dart';
import '../../../shared/location.dart';
import '../../../shared/models/advice.dart';
import '../../../shared/models/scan_result.dart';
import '../../scan/widgets/coverage_card.dart'
    show leafSpotSeriesColor, mildewSeriesColor, severityColor, severityLabel;
import '../advice_providers.dart';
import 'advice_card.dart';

/// Thresholds matching backend/app/weather.py risk_level.
const _mediumRisk = 34.0;
const _highRisk = 67.0;

Level _levelOf(num score) => score >= _highRisk
    ? Level.high
    : score >= _mediumRisk
    ? Level.medium
    : Level.low;

/// 7-day risk of powdery mildew and leaf spot for the scanned leaf: the local weather,
/// adjusted for what's already on the leaf (backend weather.adjust_for_leaf). Per disease a
/// summary row (on the leaf? this week's risk, trend, what to do), then a line chart and a
/// day-by-day table. No AI involved, so it loads in a second or two.
class RiskForecastCard extends ConsumerWidget {
  const RiskForecastCard({super.key, required this.scan});

  final ScanResult scan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final provider = riskForecastProvider(leafSeverityOf(scan));
    final forecast = ref.watch(provider);
    final adjusted = forecast.value?.leafAdjusted ?? true;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.show_chart, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Disease risk for this leaf · next 7 days',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              adjusted
                  ? "Your local weather, adjusted for what's on this leaf."
                  : 'How favourable your local weather is for each disease to spread.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            forecast.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => _Retry(
                message: describeError(e),
                onRetry: () => ref.invalidate(provider),
              ),
              data: (f) {
                if (f != null) return _ForecastBody(forecast: f, scan: scan);
                final problem =
                    ref.watch(locationProvider).value?.problem ??
                    LocationProblem.noFix;
                final text = locationProblemText(problem);
                return _Retry(
                  icon: problem == LocationProblem.noFix
                      ? Icons.refresh
                      : Icons.location_on_outlined,
                  message: text.message,
                  action: text.action,
                  onRetry: () => fixLocationProblem(ref, problem),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Retry extends StatelessWidget {
  const _Retry({
    required this.message,
    required this.onRetry,
    this.action = 'Try again',
    this.icon = Icons.refresh,
  });

  final String message;
  final VoidCallback onRetry;
  final String action;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(message, textAlign: TextAlign.center),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: onRetry,
        icon: Icon(icon),
        label: Text(action),
      ),
    ],
  );
}

class _ForecastBody extends StatelessWidget {
  const _ForecastBody({required this.forecast, required this.scan});

  final RiskForecast forecast;
  final ScanResult scan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final found = scan.primary;
    final anySprayDay = forecast.days.any((d) => d.sprayOk);
    bool on(Severity? s) => s != null && s != Severity.none;
    final showMildew = on(found?.powderyMildewSeverity);
    final showLeafSpot = on(found?.leafSpotSeverity);
    // Only diseases found on the leaf: a disease that isn't there has no spread risk to track.
    final series = [
      if (showMildew)
        (
          'Powdery mildew',
          mildewSeriesColor(b),
          forecast.powderyMildew,
          found?.powderyMildewSeverity,
        ),
      if (showLeafSpot)
        (
          'Leaf spot',
          leafSpotSeriesColor(b),
          forecast.leafSpot,
          found?.leafSpotSeverity,
        ),
    ];
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final notFound = [
      if (!showMildew) 'powdery mildew',
      if (!showLeafSpot) 'leaf spot',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (series.isEmpty)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.eco_outlined, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'No disease on this leaf, so there is no spread risk to track. '
                  'Scan again if you see white powder or brown spots.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        // One summary row per disease; the colour key doubles as the chart legend.
        for (final (i, (name, color, trend, severity)) in series.indexed) ...[
          if (i > 0) const Divider(height: 20),
          _DiseaseRow(
            name: name,
            color: color,
            trend: trend,
            severity: severity,
            dayCount: forecast.days.length,
            anySprayDay: anySprayDay,
          ),
        ],
        if (series.isNotEmpty) ...[
          const SizedBox(height: 20),
          SizedBox(
            height: 200,
            child: _RiskChart(
              days: forecast.days,
              mildew: showMildew,
              leafSpot: showLeafSpot,
            ),
          ),
        ],
        const SizedBox(height: 16),
        _DayTable(
          days: forecast.days,
          mildew: showMildew,
          leafSpot: showLeafSpot,
        ),
        const SizedBox(height: 12),
        Text(
          [
            if (showMildew)
              'Mildew risk counts warm (15–28 °C), humid but dry hours.',
            if (showLeafSpot) 'Leaf spot risk counts hours of wet leaves (rain or humidity ≥ 90 %).',
            if (series.isNotEmpty && forecast.leafAdjusted) 'A disease already on the leaf spreads more easily, so more severe means higher risk.',
            if (series.isNotEmpty && notFound.isNotEmpty)
              'Not shown: ${notFound.join(' and ')} (not found on this leaf).',
            'Spray days have ≥ 4 dry, calm daylight hours.',
          ].join(' '),
          style: muted,
        ),
      ],
    );
  }
}

/// One disease: colour key + name and this week's peak risk, then what's on the leaf and the
/// trend, then one short rule-based tip.
class _DiseaseRow extends StatelessWidget {
  const _DiseaseRow({
    required this.name,
    required this.color,
    required this.trend,
    required this.severity,
    required this.dayCount,
    required this.anySprayDay,
  });

  final String name;
  final Color color;
  final DiseaseTrend? trend;
  final Severity? severity;
  final int dayCount;
  final bool anySprayDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = trend;
    final peak = _levelOf(t?.peakRisk ?? 0);
    final onLeaf = severity != null && severity != Severity.none;
    final (icon, word) = switch (t?.direction) {
      TrendDirection.rising => (Icons.trending_up, 'Rising'),
      TrendDirection.falling => (Icons.trending_down, 'Falling'),
      _ => (Icons.trending_flat, 'Steady'),
    };
    final details = [
      if (t?.peakDay != null && t!.peakRisk >= _mediumRisk)
        'peaks ${t.peakDay}',
      if (t != null && t.highRiskDays.length == dayCount)
        'high all week'
      else if (t != null && t.highRiskDays.isNotEmpty)
        'high on ${t.highRiskDays.join(', ')}',
    ].join(' · ');
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 16,
              height: 4,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                name,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            LevelChip(level: peak, prefix: 'This week'),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _OnLeafChip(severity: severity),
            // Text.rich (not a Row) so a long "high on …" list wraps at phone width.
            Text.rich(
              TextSpan(
                children: [
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Icon(
                      icon,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  TextSpan(
                    text: ' ${details.isEmpty ? word : '$word · $details'}',
                  ),
                ],
              ),
              style: muted,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.tips_and_updates_outlined,
              size: 16,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                riskTip(
                  peak: peak,
                  onLeaf: onLeaf,
                  firstHighDay: (t?.highRiskDays.isEmpty ?? true)
                      ? null
                      : t!.highRiskDays.first,
                  anySprayDay: anySprayDay,
                ),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// One short, fixed-rule tip from this week's risk and whether the disease is on the leaf.
/// Not from the LLM: it must be the same every time for the same situation.
String riskTip({
  required Level peak,
  required bool onLeaf,
  String? firstHighDay,
  required bool anySprayDay,
}) => switch ((peak, onLeaf)) {
  (Level.high, true) =>
    anySprayDay
        ? 'Weather favours spread: treat it on the next good spray day.'
        : 'Weather favours spread: treat it as soon as a dry, calm day comes.',
  (Level.high, false) =>
    'Weather could bring infection: consider a protective spray'
        '${switch (firstHighDay) {
          null => '',
          'Today' => ' today',
          'Tomorrow' => ' today, before tomorrow',
          final day => ' before $day',
        }}.',
  (Level.medium, true) => 'It may spread: check the leaf again in 3–4 days.',
  (Level.medium, false) =>
    'Weather could allow infection: check the leaves again in 3–4 days.',
  (Level.low, true) =>
    'Weather slows it down: remove affected leaves to keep it in check.',
  (Level.low, false) => 'Low risk: no action needed.',
};

/// What the scan found for this disease: "Not on this leaf" or "On leaf: Mild".
class _OnLeafChip extends StatelessWidget {
  const _OnLeafChip({required this.severity});

  final Severity? severity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = severity;
    final onLeaf = s != null && s != Severity.none;
    final color = onLeaf ? severityColor(s) : theme.colorScheme.outline;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: onLeaf
            ? color.withValues(alpha: 0.16)
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Text(
        s == null
            ? 'Leaf not checked'
            : onLeaf
            ? 'On leaf: ${severityLabel(s)}'
            : 'Not on this leaf',
        style: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: onLeaf
              ? Color.lerp(color, theme.colorScheme.onSurface, 0.45)
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _RiskChart extends StatelessWidget {
  const _RiskChart({
    required this.days,
    required this.mildew,
    required this.leafSpot,
  });

  final List<DayRisk> days;

  /// Which diseases get a line (only those on the leaf).
  final bool mildew;
  final bool leafSpot;

  String _dayShort(int i) => i == 0 ? 'Today' : days[i].weekday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    LineChartBarData line(Color color, int Function(DayRisk) value) =>
        LineChartBarData(
          spots: [
            for (final (i, d) in days.indexed)
              FlSpot(i.toDouble(), value(d).toDouble()),
          ],
          isCurved: true,
          curveSmoothness: 0.25,
          preventCurveOverShooting: true,
          color: color,
          barWidth: 2,
          dotData: FlDotData(
            getDotPainter: (_, _, _, _) => FlDotCirclePainter(
              radius: 4,
              color: color,
              strokeWidth: 2,
              strokeColor: theme.colorScheme.surfaceContainerLow,
            ),
          ),
        );

    HorizontalLine zone(double y, String label) => HorizontalLine(
      y: y,
      color: theme.colorScheme.outlineVariant,
      strokeWidth: 1,
      dashArray: [4, 4],
      label: HorizontalLineLabel(
        show: true,
        alignment: Alignment.topRight,
        padding: const EdgeInsets.only(right: 2, bottom: 2),
        style: muted,
        labelResolver: (_) => label,
      ),
    );

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: (days.length - 1).toDouble(),
        minY: 0,
        maxY: 100,
        borderData: FlBorderData(show: false),
        gridData: const FlGridData(show: false),
        extraLinesData: ExtraLinesData(
          horizontalLines: [
            zone(_mediumRisk, 'Medium'),
            zone(_highRisk, 'High risk'),
          ],
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 36,
              interval: 50,
              getTitlesWidget: (value, meta) => SideTitleWidget(
                meta: meta,
                child: Text('${value.toInt()}', style: muted),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final i = value.toInt();
                if (i != value || i < 0 || i >= days.length) {
                  return const SizedBox.shrink();
                }
                return SideTitleWidget(
                  meta: meta,
                  child: Text(_dayShort(i), style: muted),
                );
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => theme.colorScheme.inverseSurface,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipItems: (spots) {
              final ink = TextStyle(color: theme.colorScheme.onInverseSurface);
              return [
                for (final s in spots)
                  () {
                    final d = days[s.x.toInt()];
                    final isMildew = mildew && s.barIndex == 0;
                    final (name, level, weatherOnly) = isMildew
                        ? (
                            'Mildew',
                            d.powderyMildewLevel,
                            d.powderyMildewWeatherRisk,
                          )
                        : ('Leaf spot', d.leafSpotLevel, d.leafSpotWeatherRisk);
                    final header = s == spots.first ? '${d.label}\n' : '';
                    // Show the weather-only score when the leaf changed it.
                    final note =
                        weatherOnly != null && weatherOnly != s.y.toInt()
                        ? ' (weather $weatherOnly)'
                        : '';
                    return LineTooltipItem(
                      '$header$name ${s.y.toInt()} · ${_levelWord(level)}$note',
                      ink,
                    );
                  }(),
              ];
            },
          ),
        ),
        lineBarsData: [
          if (mildew) line(mildewSeriesColor(b), (d) => d.powderyMildewRisk),
          if (leafSpot) line(leafSpotSeriesColor(b), (d) => d.leafSpotRisk),
        ],
      ),
    );
  }
}

String _levelWord(Level l) => switch (l) {
  Level.low => 'Low',
  Level.medium => 'Medium',
  Level.high => 'High',
};

/// The same forecast as a table: which days are risky, wet, or good for spraying.
class _DayTable extends StatelessWidget {
  const _DayTable({
    required this.days,
    required this.mildew,
    required this.leafSpot,
  });

  final List<DayRisk> days;

  /// Which disease rows to show (only those on the leaf); weather rows always show.
  final bool mildew;
  final bool leafSpot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.labelSmall;
    final muted = small?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    Widget cell(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 1),
      child: Center(child: child),
    );
    Widget rowLabel(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(text, style: small?.copyWith(fontWeight: FontWeight.w600)),
    );

    return Table(
      columnWidths: const {0: FixedColumnWidth(64)},
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          children: [
            const SizedBox.shrink(),
            for (final (i, d) in days.indexed)
              cell(
                Text(
                  i == 0 ? 'Today' : d.weekday,
                  style: small?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
        if (mildew)
          TableRow(
            children: [
              rowLabel('Mildew'),
              for (final d in days)
                cell(_LevelCell(level: d.powderyMildewLevel)),
            ],
          ),
        if (leafSpot)
          TableRow(
            children: [
              rowLabel('Leaf spot'),
              for (final d in days) cell(_LevelCell(level: d.leafSpotLevel)),
            ],
          ),
        TableRow(
          children: [
            rowLabel('Rain'),
            for (final d in days)
              cell(
                Text(
                  d.rainMm >= 0.5 ? '${d.rainMm.toStringAsFixed(0)} mm' : '–',
                  style: d.rainMm >= 0.5 ? small : muted,
                ),
              ),
          ],
        ),
        TableRow(
          children: [
            rowLabel('Max °C'),
            for (final d in days)
              cell(
                Text(
                  d.tempMaxC == null ? '–' : '${d.tempMaxC!.round()}°',
                  style: small,
                ),
              ),
          ],
        ),
        TableRow(
          children: [
            rowLabel('Spray'),
            for (final d in days)
              cell(
                d.sprayOk
                    ? Tooltip(
                        message: 'Good spray window',
                        child: Icon(
                          Icons.check_circle,
                          size: 18,
                          color: theme.colorScheme.primary,
                        ),
                      )
                    : Text('–', style: muted),
              ),
          ],
        ),
      ],
    );
  }
}

class _LevelCell extends StatelessWidget {
  const _LevelCell({required this.level});

  final Level level;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = levelColor(level);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: level == Level.low ? 0.10 : 0.22),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        switch (level) {
          Level.low => 'Low',
          Level.medium => 'Med',
          Level.high => 'High',
        },
        textAlign: TextAlign.center,
        style: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: Color.lerp(color, theme.colorScheme.onSurface, 0.45),
        ),
      ),
    );
  }
}
