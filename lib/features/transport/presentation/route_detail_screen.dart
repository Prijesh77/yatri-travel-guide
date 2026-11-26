import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../core/presentation/formatters.dart';
import '../../../core/presentation/l10n.dart';
import '../../../core/presentation/widgets.dart';
import '../../../core/theme/app_theme.dart';
import '../../location/presentation/location_picker.dart';
import '../../map/presentation/map_screen.dart';
import '../application/transport_providers.dart';
import '../domain/route_network.dart';
import 'transit_screen.dart';

/// One bus route: who runs it, when, how much, and every stop in order on a
/// road map. When opened from a journey, the ride is highlighted.
class RouteDetailScreen extends ConsumerWidget {
  const RouteDetailScreen({super.key, required this.routeId, this.boardId, this.alightId});

  final String routeId;

  /// Stops of the traveller's ride, highlighted when set.
  final String? boardId;
  final String? alightId;

  static Future<void> open(BuildContext context, String routeId, {String? boardId, String? alightId}) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RouteDetailScreen(routeId: routeId, boardId: boardId, alightId: alightId),
        ),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final y = context.yatri;
    final network = ref.watch(routeNetworkProvider).value;
    final route = network?.routes.where((r) => r.id == routeId).firstOrNull;
    if (network == null || route == null) {
      return Scaffold(
        appBar: AppBar(title: Text(routeId)),
        body: Center(child: network == null ? const CircularProgressIndicator() : Text(l10n.noResults)),
      );
    }

    final cum = <double>[0];
    for (var i = 1; i < route.stops.length; i++) {
      cum.add(cum.last + network.segmentKm(route, i));
    }
    final board = boardId == null ? -1 : route.stops.indexWhere((s) => s.id == boardId);
    final alight = alightId == null ? -1 : route.stops.indexWhere((s) => s.id == alightId);
    final hasRide = board >= 0 && alight >= 0 && board != alight;
    final lo = hasRide ? (board < alight ? board : alight) : -1;
    final hi = hasRide ? (board < alight ? alight : board) : -1;

    final hours = route.serviceHours ?? network.bus.serviceHours;
    final minFare = network.bus.fareSlabs.first.fare;
    final maxFare = network.bus.fareForKm(cum.last);
    final fareText = route.flatFare != null
        ? l10n.flatFareValue(l10n.npr(l10n.amount(route.flatFare!)))
        : l10n.fareByDistance(
            minFare == maxFare
                ? l10n.npr(l10n.amount(minFare))
                : l10n.nprRange(l10n.amount(minFare), l10n.amount(maxFare)),
          );

    void routeTo(TransitStop stop) {
      ref.read(transitDestinationProvider.notifier).set(LocationChoice(stop.name, stop.location, LocationKind.stop));
      ref.read(rootTabProvider.notifier).select(RootTab.transit);
      Navigator.of(context).popUntil((r) => r.isFirst);
    }

    return Scaffold(
      appBar: AppBar(title: Text(route.id)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(route.name, style: theme.textTheme.titleLarge),
                const SizedBox(height: 2),
                Text(
                  [route.operator, route.vehicle].where((s) => s.isNotEmpty).join(' · '),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    routeStatusTag(context, route.status),
                    TagChip(
                      l10n.runsHours(
                        l10n.hoursRange(l10n.minuteOfDayTime(hours.startMinute), l10n.minuteOfDayTime(hours.endMinute)),
                      ),
                      icon: Icons.schedule,
                      color: y.transit,
                      background: y.transitContainer,
                    ),
                    if (route.frequencyMinutes != null)
                      TagChip(
                        l10n.everyMinutes(route.frequencyMinutes!),
                        icon: Icons.repeat,
                        color: y.transit,
                        background: y.transitContainer,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(Icons.straighten, size: 18, color: theme.colorScheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text(l10n.routeLength(l10n.distance(cum.last)), style: theme.textTheme.bodyMedium),
                    const SizedBox(width: 16),
                    Icon(Icons.confirmation_number_outlined, size: 18, color: theme.colorScheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Expanded(child: Text(fareText, style: theme.textTheme.bodyMedium)),
                  ],
                ),
                const SizedBox(height: 14),
                RoutePreviewMap(
                  route: route,
                  fromIndex: hasRide ? board : null,
                  toIndex: hasRide ? alight : null,
                  onTap: () => MapScreen.open(context, route: route),
                ),
              ],
            ),
          ),
          SectionLabel(l10n.routeStopsTitle(route.stops.length)),
          for (final (i, stop) in route.stops.indexed)
            _StopRow(
              stop: stop,
              km: cum[i],
              isFirst: i == 0,
              isLast: i == route.stops.length - 1,
              inRide: hasRide && i >= lo && i <= hi,
              rideEdge: hasRide && (i == board || i == alight),
              onRouteHere: () => routeTo(stop),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (route.missingStops.isNotEmpty) _note(context, l10n.stopsMissing(route.missingStops.length)),
                if (route.notes.isNotEmpty) _note(context, route.notes),
                if (route.source.isNotEmpty) _note(context, l10n.routeSourceLine(route.source)),
                _note(context, l10n.routePathNote),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Widget _note(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// "Verified 2026" or "Reported – verify" style tag for a route.
Widget routeStatusTag(BuildContext context, RouteStatus status) {
  final l10n = context.l10n;
  final y = context.yatri;
  return status.isVerified
      ? TagChip(l10n.routeStatus(status.name), icon: Icons.verified, color: y.event, background: y.eventContainer)
      : TagChip(l10n.routeStatus(status.name), icon: Icons.help_outline, color: y.alert, background: y.alertContainer);
}

/// One stop on the route line: a dot on a vertical line, name and distance.
class _StopRow extends StatelessWidget {
  const _StopRow({
    required this.stop,
    required this.km,
    required this.isFirst,
    required this.isLast,
    required this.inRide,
    required this.rideEdge,
    required this.onRouteHere,
  });

  final TransitStop stop;
  final double km;
  final bool isFirst;
  final bool isLast;
  final bool inRide;
  final bool rideEdge;
  final VoidCallback onRouteHere;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final y = context.yatri;
    final lineColor = inRide ? y.transit : theme.colorScheme.outlineVariant;
    final big = isFirst || isLast || rideEdge;

    return InkWell(
      onTap: onRouteHere,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(width: 16),
            SizedBox(
              width: 24,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Column(
                    children: [
                      Expanded(child: Container(width: 3, color: isFirst ? Colors.transparent : lineColor)),
                      Expanded(child: Container(width: 3, color: isLast ? Colors.transparent : lineColor)),
                    ],
                  ),
                  Container(
                    width: big ? 14 : 10,
                    height: big ? 14 : 10,
                    decoration: BoxDecoration(
                      color: rideEdge ? y.transit : theme.colorScheme.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: inRide || big ? y.transit : theme.colorScheme.outline, width: 2.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      stop.name,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: big || inRide ? FontWeight.w700 : FontWeight.w500,
                        color: inRide ? y.transit : null,
                      ),
                    ),
                    if (!isFirst || stop.accuracy == StopAccuracy.rough)
                      Text(
                        [
                          if (!isFirst) l10n.distance(km),
                          if (stop.accuracy == StopAccuracy.rough) l10n.roughStop,
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: l10n.routeHere,
              icon: Icon(Icons.directions_outlined, color: theme.colorScheme.onSurfaceVariant),
              onPressed: onRouteHere,
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

/// Every bus route, searchable by number, name, operator or stop.
class RoutesScreen extends ConsumerStatefulWidget {
  const RoutesScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RoutesScreen()));

  @override
  ConsumerState<RoutesScreen> createState() => _RoutesScreenState();
}

class _RoutesScreenState extends ConsumerState<RoutesScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final y = context.yatri;
    final network = ref.watch(routeNetworkProvider).value;
    final q = _q.trim().toLowerCase();
    bool match(BusRoute r) =>
        q.isEmpty ||
        r.id.toLowerCase().contains(q) ||
        r.name.toLowerCase().contains(q) ||
        r.operator.toLowerCase().contains(q) ||
        r.stops.any((s) => s.name.toLowerCase().contains(q));
    final routes = [
      for (final r in network?.routes ?? const <BusRoute>[])
        if (match(r)) r,
    ];

    return Scaffold(
      appBar: AppBar(title: Text(l10n.allRoutes)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              decoration: InputDecoration(hintText: l10n.searchRoutesHint, prefixIcon: const Icon(Icons.search)),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Expanded(
            child: routes.isEmpty
                ? Center(child: Text(l10n.noResults))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: routes.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final r = routes[i];
                      return SoftCard(
                        padding: const EdgeInsets.all(12),
                        onTap: () => RouteDetailScreen.open(context, r.id),
                        child: Row(
                          children: [
                            Container(
                              constraints: const BoxConstraints(minWidth: 64),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              decoration: BoxDecoration(
                                color: y.transitContainer,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                r.id,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: y.transit,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    r.name,
                                    style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  Text(
                                    [
                                      r.operator,
                                      r.vehicle,
                                      l10n.stopsCount(r.stops.length),
                                    ].where((s) => s.isNotEmpty).join(' · '),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              r.status.isVerified ? Icons.verified : Icons.help_outline,
                              size: 18,
                              color: r.status.isVerified ? y.event : y.alert,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
