import 'package:flutter/material.dart';

import '../../../core/presentation/formatters.dart';
import '../../../core/presentation/l10n.dart';
import '../../../core/presentation/widgets.dart';
import '../../../core/theme/app_theme.dart';
import '../domain/journey_planner.dart';
import '../domain/route_network.dart';
import 'route_detail_screen.dart';

/// Route option card from the Transit wireframe: route + vehicle, where to
/// board, frequency, total time and fare. Expands to step-by-step directions.
class JourneyCard extends StatefulWidget {
  const JourneyCard({
    super.key,
    required this.journey,
    this.group,
    this.isBest = false,
    this.onShowMap,
    this.lastBusMinute,
  });

  final Journey journey;

  /// Other routes serving the same stops, shown as alternatives.
  final JourneyGroup? group;
  final bool isBest;
  final VoidCallback? onShowMap;

  /// Set when the first bus stops running soon (minute of day).
  final int? lastBusMinute;

  @override
  State<JourneyCard> createState() => _JourneyCardState();
}

class _JourneyCardState extends State<JourneyCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final y = context.yatri;
    final j = widget.journey;
    final first = j.rides.first;
    final firstWalk = j.legs.first is WalkLeg ? (j.legs.first as WalkLeg).minutes : 0;
    final idsPerRide =
        widget.group?.routeIdsPerRide ??
        [
          for (final r in j.rides) [r.route.id],
        ];
    final title = idsPerRide.map((ids) => ids.join(' / ')).join(' → ');
    final vehicle = first.route.vehicle;
    final freq = first.route.frequencyMinutes;
    final accent = widget.isBest ? y.transit : null;

    return SoftCard(
      highlighted: widget.isBest,
      onTap: () => setState(() => _expanded = !_expanded),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.directions_bus, size: 20, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '$title · $vehicle',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: accent),
                ),
              ),
              if (freq != null)
                Text(l10n.everyMinutes(freq), style: theme.textTheme.labelMedium?.copyWith(color: accent)),
            ],
          ),
          const SizedBox(height: 4),
          Text(l10n.boardAt(first.board.name, firstWalk), style: theme.textTheme.bodyMedium),
          Text(
            l10n.rideTowards(first.route.id, _terminus(first).name),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Text(
            '${l10n.totalTime(l10n.duration(j.totalMinutes))} · ${l10n.npr(l10n.amount(j.fare))}',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              routeStatusTag(context, j.weakestStatus),
              if (j.transfers > 0)
                TagChip(
                  l10n.changes(j.transfers),
                  color: theme.colorScheme.onSurfaceVariant,
                  background: theme.colorScheme.surfaceContainerHighest,
                ),
              if (widget.lastBusMinute != null)
                TagChip(
                  l10n.lastBusAround(l10n.minuteOfDayTime(widget.lastBusMinute!)),
                  icon: Icons.nightlight_outlined,
                  color: y.alert,
                  background: y.alertContainer,
                ),
              if (j.hasRoughStop) TagChip(l10n.roughStop, color: y.alert, background: y.alertContainer),
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !_expanded
                ? const SizedBox(width: double.infinity)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Divider(height: 20),
                      for (final (i, leg) in j.legs.indexed)
                        // A destination at the stop itself needs no walking step.
                        if (leg is! WalkLeg || leg.km >= 0.05)
                          _LegRow(
                            leg: leg,
                            routeLabel: leg is RideLeg ? idsPerRide[j.rides.indexOf(leg)].join(' / ') : null,
                            isLast: i == j.legs.length - 1,
                          ),
                      if (widget.onShowMap != null)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: widget.onShowMap,
                            icon: const Icon(Icons.map_outlined),
                            label: Text(l10n.showOnMap),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// The end of the line in the direction of travel ("towards ...").
TransitStop _terminus(RideLeg ride) {
  final stops = ride.route.stops;
  return stops.indexOf(ride.alight) >= stops.indexOf(ride.board) ? stops.last : stops.first;
}

/// Stops passed between boarding and getting off.
List<TransitStop> _passed(RideLeg ride) {
  final stops = ride.route.stops;
  final a = stops.indexOf(ride.board), b = stops.indexOf(ride.alight);
  return a <= b ? stops.sublist(a + 1, b) : stops.sublist(b + 1, a).reversed.toList();
}

class _LegRow extends StatelessWidget {
  const _LegRow({required this.leg, required this.isLast, this.routeLabel});
  final JourneyLeg leg;
  final bool isLast;

  /// Route ids that serve this ride ("SAJ-01 / SAJ-02").
  final String? routeLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final y = context.yatri;
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    final Widget body;
    final IconData icon;
    switch (leg) {
      case WalkLeg(:final toStop?, fromStop: null, :final km):
        icon = Icons.directions_walk;
        body = _texts(context, l10n.walkTo(toStop.name), '${l10n.duration(leg.minutes)} · ${l10n.distance(km)}');
      case WalkLeg(:final fromStop?, :final toStop?, :final km):
        icon = Icons.transfer_within_a_station;
        body = _texts(
          context,
          l10n.walkBetween(fromStop.name, toStop.name),
          '${l10n.duration(leg.minutes)} · ${l10n.distance(km)}',
        );
      case WalkLeg(:final km):
        icon = Icons.directions_walk;
        body = _texts(context, l10n.walkToDestination, '${l10n.duration(leg.minutes)} · ${l10n.distance(km)}');
      case final RideLeg ride:
        icon = Icons.directions_bus;
        final passed = _passed(ride);
        final names = passed.take(3).map((s) => s.name).join(', ');
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.rideTowards(routeLabel ?? ride.route.id, _terminus(ride).name),
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: y.transit),
            ),
            Text(l10n.getOffAt(ride.alight.name, l10n.stopsCount(ride.stopCount)), style: theme.textTheme.bodyMedium),
            if (passed.isNotEmpty)
              Text(
                l10n.viaStops(passed.length > 3 ? l10n.andMoreStops(names, passed.length - 3) : names),
                style: muted,
              ),
            Text(
              '${l10n.duration(ride.rideMinutes)} · ${l10n.distance(ride.km)} · ${l10n.waitAbout(ride.waitMinutes)} · '
              '${l10n.npr(l10n.amount(ride.fare))}',
              style: muted,
            ),
            TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () =>
                  RouteDetailScreen.open(context, ride.route.id, boardId: ride.board.id, alightId: ride.alight.id),
              child: Text(l10n.seeAllStops),
            ),
          ],
        );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 4 : 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: leg is RideLeg ? y.transit : theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(child: body),
        ],
      ),
    );
  }

  static Widget _texts(BuildContext context, String title, String sub) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.bodyMedium),
        Text(sub, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}
