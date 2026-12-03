import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/api_client.dart';
import '../../shared/location.dart';
import '../../shared/models/advice.dart';
import '../../shared/models/scan_result.dart';

/// The scanned leaf's severity per disease; the risk forecast is adjusted for it.
typedef LeafSeverity = ({Severity? mildew, Severity? leafSpot});

LeafSeverity leafSeverityOf(ScanResult scan) => (
  mildew: scan.primary?.powderyMildewSeverity,
  leafSpot: scan.primary?.leafSpotSeverity,
);

/// 7-day disease-risk forecast at the device location, adjusted for the scanned leaf;
/// null when location is unavailable.
final riskForecastProvider = FutureProvider.autoDispose
    .family<RiskForecast?, LeafSeverity>((ref, leaf) async {
      final position = (await ref.watch(locationProvider.future)).position;
      if (position == null) return null;
      return ref
          .watch(apiClientProvider)
          .getRiskForecast(
            position.latitude,
            position.longitude,
            mildew: leaf.mildew,
            leafSpot: leaf.leafSpot,
          );
    });
