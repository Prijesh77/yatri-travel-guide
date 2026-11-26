import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/geo/geo_point.dart';
import '../../../core/presentation/formatters.dart';
import '../../../core/presentation/l10n.dart';
import '../../../core/theme/app_theme.dart';
import '../../alerts/application/alerts_providers.dart';
import '../../alerts/domain/condition_alert.dart';
import '../../itinerary/application/itinerary_controller.dart';
import '../../location/application/location_providers.dart';
import '../../places/domain/place_category.dart';
import '../../places/presentation/category_filter_bar.dart';
import '../../places/presentation/place_detail_screen.dart';
import '../../places/presentation/place_widgets.dart';
import '../../recommendations/application/recommendation_providers.dart';
import '../../recommendations/domain/scored_place.dart';
import '../../transport/application/transport_providers.dart';
import '../../transport/domain/journey_planner.dart';
import '../../transport/domain/route_network.dart';
import '../application/map_providers.dart';

LatLng _ll(GeoPoint p) => LatLng(p.lat, p.lng);

/// Map of all places, live alerts, and either the day's plan or a bus
/// journey. Opened from Transit, Plan, Live conditions and detail screens.
class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({
    super.key,
    this.focus = const [],
    this.showPlan = false,
    this.journey,
    this.from,
    this.to,
    this.route,
  });

  /// One point zooms in; several are fitted into view.
  final List<GeoPoint> focus;
  final bool showPlan;
  final Journey? journey;
  final GeoPoint? from;
  final GeoPoint? to;

  /// A whole bus route with all its stops (from the route details page).
  final BusRoute? route;

  static Future<void> open(
    BuildContext context, {
    List<GeoPoint> focus = const [],
    bool showPlan = false,
    Journey? journey,
    GeoPoint? from,
    GeoPoint? to,
    BusRoute? route,
  }) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            MapScreen(focus: focus, showPlan: showPlan, journey: journey, from: from, to: to, route: route),
      ));

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  /// One per map screen; the TileLayer disposes it when the screen closes.
  late final TileProvider _tileProvider = ref.read(mapTileProviderFactoryProvider)();
  final _map = MapController();
  PlaceCategory? _category;

  /// The journey (or route) as drawable pieces: rides along the road and
  /// walks as dotted straight lines.
  List<_Piece> _pieces(RouteNetwork? network) {
    List<LatLng> ride(BusRoute route, int a, int b) {
      final shape = network?.shapes[route.id];
      if (shape != null) return [for (final p in shape.betweenStops(a, b)) _ll(p)];
      final stops = route.stops;
      final part = a <= b ? stops.sublist(a, b + 1) : stops.sublist(b, a + 1).reversed;
      return [for (final s in part) _ll(s.location)];
    }

    if (widget.route case final route?) {
      return [_Piece(ride(route, 0, route.stops.length - 1), walk: false)];
    }
    final j = widget.journey;
    if (j == null) return const [];
    final pieces = <_Piece>[];
    for (final leg in j.legs) {
      switch (leg) {
        case WalkLeg(:final fromStop, :final toStop):
          final a = fromStop?.location ?? widget.from;
          final b = toStop?.location ?? widget.to;
          if (a != null && b != null && a != b) pieces.add(_Piece([_ll(a), _ll(b)], walk: true));
        case RideLeg(:final route, :final board, :final alight):
          pieces.add(_Piece(ride(route, route.stops.indexOf(board), route.stops.indexOf(alight)), walk: false));
      }
    }
    return pieces;
  }

  /// Stops passed on the way (not where you board or get off).
  List<TransitStop> get _intermediateStops {
    if (widget.route case final route?) return route.stops;
    final j = widget.journey;
    if (j == null) return const [];
    return [
      for (final ride in j.rides)
        for (final s in _between(ride.route.stops, ride.route.stops.indexOf(ride.board), ride.route.stops.indexOf(ride.alight)))
          s,
    ];
  }

  static List<TransitStop> _between(List<TransitStop> stops, int a, int b) =>
      a <= b ? stops.sublist(a + 1, b) : stops.sublist(b + 1, a);

  /// Drops consecutive duplicate points, e.g. a destination at the bus stop,
  /// so the route line has no zero-length segments.
  static List<LatLng> _withoutRepeats(List<LatLng> points) => [
        for (var i = 0; i < points.length; i++)
          if (i == 0 || points[i] != points[i - 1]) points[i],
      ];

  /// Points the first view should show: the focus, the journey, or the plan.
  List<LatLng> _initialPoints() {
    final points = <LatLng>[
      ...widget.focus.map(_ll),
      for (final piece in _pieces(ref.read(routeNetworkProvider).value)) ...piece.points,
      if (widget.from != null && widget.journey == null) _ll(widget.from!),
      if (widget.to != null && widget.journey == null) _ll(widget.to!),
    ];
    if (widget.showPlan) {
      final it = ref.read(itineraryControllerProvider).value;
      if (it != null && !it.isEmpty) {
        points
          ..add(_ll(it.request.start.location))
          ..addAll(it.stops.map((s) => _ll(s.place.location)));
      }
    }
    return points;
  }

  /// The starting camera is passed to [MapOptions] instead of moving the map
  /// in `onMapReady`: moving it there leaves flutter_map's tile layer showing
  /// no tiles (the grey-map bug).
  MapOptions _options() {
    final points = _initialPoints();
    return MapOptions(
      crs: const _ValleyCrs(),
      initialCenter: points.length == 1 ? points.single : _ll(ValleyBounds.center),
      initialZoom: points.length == 1 ? 15 : 12,
      initialCameraFit: points.length > 1
          ? CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.all(56), maxZoom: 16)
          : null,
      minZoom: 9,
      maxZoom: 18,
    );
  }

  late final MapOptions _mapOptions = _options();

  @override
  Widget build(BuildContext context) {
    final ranked = ref.watch(rankedPlacesProvider).value ?? const <ScoredPlace>[];
    final itinerary = widget.showPlan ? ref.watch(itineraryControllerProvider).value : null;
    final here = ref.watch(userLocationProvider);
    final alerts = [for (final a in ref.watch(activeAlertsProvider)) if (a.location != null) a];
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;

    final planIds = {for (final s in itinerary?.stops ?? const []) s.place.id};
    final visible = [
      for (final s in ranked)
        if ((_category == null || s.place.hasCategory(_category!)) && !planIds.contains(s.place.id)) s,
    ];
    final planPoints = _withoutRepeats([
      if (itinerary != null && !itinerary.isEmpty) ...[
        _ll(itinerary.request.start.location),
        for (final s in itinerary.stops) _ll(s.place.location),
      ],
    ]);
    final pieces = _pieces(ref.watch(routeNetworkProvider).value);
    final passedStops = _intermediateStops;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.tabMap)),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: _mapOptions,
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'np.yatri.yatri',
                tileProvider: _tileProvider,
              ),
              CircleLayer(circles: [
                for (final a in alerts)
                  CircleMarker(
                    point: _ll(a.location!),
                    radius: a.radiusKm * 1000,
                    useRadiusInMeter: true,
                    color: (a.isEvent ? context.yatri.event : context.yatri.alert).withValues(alpha: 0.18),
                    borderColor: a.isEvent ? context.yatri.event : context.yatri.alert,
                    borderStrokeWidth: 1.5,
                  ),
              ]),
              PolylineLayer(
                polylines: [
                  if (planPoints.length > 1)
                    Polyline(
                      points: planPoints,
                      strokeWidth: 4,
                      color: scheme.primary,
                      borderStrokeWidth: 2,
                      borderColor: Colors.white,
                      pattern: StrokePattern.dashed(segments: const [12, 6]),
                    ),
                  for (final piece in pieces)
                    if (piece.points.length > 1)
                      piece.walk
                          ? Polyline(
                              points: piece.points,
                              strokeWidth: 4,
                              color: scheme.onSurfaceVariant,
                              pattern: const StrokePattern.dotted(),
                            )
                          : Polyline(
                              points: piece.points,
                              strokeWidth: 5,
                              color: context.yatri.transit,
                              borderStrokeWidth: 2,
                              borderColor: Colors.white,
                            ),
                ],
              ),
              CircleLayer(circles: [
                for (final stop in passedStops)
                  CircleMarker(
                    point: _ll(stop.location),
                    radius: 4,
                    color: Colors.white,
                    borderColor: context.yatri.transit,
                    borderStrokeWidth: 2,
                  ),
              ]),
              MarkerLayer(
                markers: [
                  for (final s in visible)
                    Marker(
                      point: _ll(s.place.location),
                      width: 32,
                      height: 32,
                      child: _PlaceMarker(scored: s, onTap: () => _showPlaceSheet(s)),
                    ),
                  for (final a in alerts)
                    Marker(
                      point: _ll(a.location!),
                      width: 30,
                      height: 30,
                      child: Tooltip(
                        message: a.title,
                        child: CircleAvatar(
                          backgroundColor: a.isEvent ? context.yatri.event : context.yatri.alert,
                          child: Icon(a.isEvent ? Icons.celebration : Icons.warning_amber, size: 16, color: Colors.white),
                        ),
                      ),
                    ),
                  if (itinerary != null && !itinerary.isEmpty) ...[
                    Marker(
                      point: _ll(itinerary.request.start.location),
                      width: 28,
                      height: 28,
                      child: Icon(Icons.trip_origin, color: scheme.primary, size: 28),
                    ),
                    for (final (i, stop) in itinerary.stops.indexed)
                      Marker(
                        point: _ll(stop.place.location),
                        width: 36,
                        height: 36,
                        child: GestureDetector(
                          onTap: () => PlaceDetailScreen.open(context, stop.place.id),
                          child: CircleAvatar(
                            backgroundColor: scheme.primary,
                            child: Text('${i + 1}',
                                style: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ),
                  ],
                  if (widget.route case final route?) ...[
                    Marker(point: _ll(route.stops.first.location), width: 22, height: 22, child: const _StopDot()),
                    Marker(point: _ll(route.stops.last.location), width: 22, height: 22, child: const _StopDot()),
                  ],
                  if (widget.journey != null)
                    for (final ride in widget.journey!.rides) ...[
                      Marker(point: _ll(ride.board.location), width: 22, height: 22, child: const _StopDot()),
                      Marker(point: _ll(ride.alight.location), width: 22, height: 22, child: const _StopDot()),
                    ],
                  if (widget.from != null)
                    Marker(point: _ll(widget.from!), width: 26, height: 26, child: _EndDot(color: context.yatri.origin)),
                  if (widget.to != null)
                    Marker(point: _ll(widget.to!), width: 26, height: 26, child: _EndDot(color: context.yatri.destination)),
                  if (here != null)
                    Marker(
                      point: _ll(here),
                      width: 22,
                      height: 22,
                      child: Tooltip(
                        message: l10n.youAreHere,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.blue,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                            boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black26)],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const RichAttributionWidget(
                attributions: [TextSourceAttribution('OpenStreetMap contributors')],
              ),
            ],
          ),
          Positioned(
            top: 8,
            left: 0,
            right: 0,
            child: CategoryFilterBar(selected: _category, onSelected: (c) => setState(() => _category = c)),
          ),
        ],
      ),
      floatingActionButton: here == null
          ? null
          : FloatingActionButton.small(
              tooltip: l10n.youAreHere,
              onPressed: () => _map.move(_ll(here), 15),
              child: const Icon(Icons.my_location),
            ),
    );
  }

  void _showPlaceSheet(ScoredPlace s) {
    final l10n = context.l10n;
    final place = s.place;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CategoryAvatar(place.category),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(place.displayName(l10n.localeName), style: Theme.of(context).textTheme.titleMedium),
                        Text('${l10n.cityName(place.city.name)} · ${l10n.categoryName(place.category.name)}'),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SuitabilityBadge(suitability: s.suitability, label: l10n.suitability(s.suitability.name)),
              const SizedBox(height: 8),
              if (l10n.cardReason(s).isNotEmpty) ReasonLine(text: l10n.cardReason(s), positive: s.isAvailable),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    PlaceDetailScreen.open(context, place.id);
                  },
                  child: Text(l10n.details),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaceMarker extends StatelessWidget {
  const _PlaceMarker({required this.scored, required this.onTap});
  final ScoredPlace scored;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final category = scored.place.category;
    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: scored.isAvailable ? 1 : 0.5,
        child: Container(
          decoration: BoxDecoration(
            color: category.color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: const [BoxShadow(blurRadius: 3, color: Colors.black26)],
          ),
          child: Icon(category.icon, color: Colors.white, size: 16),
        ),
      ),
    );
  }
}

class _StopDot extends StatelessWidget {
  const _StopDot();

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          border: Border.all(color: context.yatri.transit, width: 4),
        ),
      );
}

class _EndDot extends StatelessWidget {
  const _EndDot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black26)],
        ),
      );
}

/// Opens the map centred on an alert.
void openAlertOnMap(BuildContext context, ConditionAlert alert) {
  if (alert.location != null) MapScreen.open(context, focus: [alert.location!]);
}

/// Web Mercator (what OpenStreetMap tiles use) without repeating the world
/// sideways. Yatri only shows the Kathmandu Valley, and with world copies on,
/// flutter_map 8's polyline painter can throw "Infinite loop going beyond 30"
/// while drawing a route.
class _ValleyCrs extends Epsg3857 {
  const _ValleyCrs();

  @override
  bool get replicatesWorldLongitude => false;
}

/// One part of a journey drawn on the map.
class _Piece {
  const _Piece(this.points, {required this.walk});
  final List<LatLng> points;
  final bool walk;
}

/// Small, non-interactive map of one bus route for the route details page.
/// The part between [fromIndex] and [toIndex] (your ride) is highlighted.
class RoutePreviewMap extends ConsumerStatefulWidget {
  const RoutePreviewMap({super.key, required this.route, this.fromIndex, this.toIndex, this.onTap, this.height = 200});

  final BusRoute route;
  final int? fromIndex;
  final int? toIndex;
  final VoidCallback? onTap;
  final double height;

  @override
  ConsumerState<RoutePreviewMap> createState() => _RoutePreviewMapState();
}

class _RoutePreviewMapState extends ConsumerState<RoutePreviewMap> {
  late final TileProvider _tileProvider = ref.read(mapTileProviderFactoryProvider)();

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    final shape = ref.watch(routeNetworkProvider).value?.shapes[route.id];
    List<LatLng> part(int a, int b) => shape != null
        ? [for (final p in shape.betweenStops(a, b)) _ll(p)]
        : [for (final s in route.stops.sublist(a < b ? a : b, (a < b ? b : a) + 1)) _ll(s.location)];
    final whole = part(0, route.stops.length - 1);
    final ride = widget.fromIndex != null && widget.toIndex != null ? part(widget.fromIndex!, widget.toIndex!) : null;
    final y = context.yatri;

    return SizedBox(
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.radiusL - 2),
        child: Stack(
          children: [
            FlutterMap(
              options: MapOptions(
                crs: const _ValleyCrs(),
                initialCameraFit: CameraFit.coordinates(
                  coordinates: [...whole, for (final s in route.stops) _ll(s.location)],
                  padding: const EdgeInsets.all(24),
                  maxZoom: 16,
                ),
                interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'np.yatri.yatri',
                  tileProvider: _tileProvider,
                ),
                PolylineLayer(polylines: [
                  Polyline(
                    points: whole,
                    strokeWidth: ride == null ? 5 : 4,
                    color: ride == null ? y.transit : y.transit.withValues(alpha: 0.4),
                    borderStrokeWidth: 1.5,
                    borderColor: Colors.white,
                  ),
                  if (ride != null)
                    Polyline(points: ride, strokeWidth: 6, color: y.transit, borderStrokeWidth: 2, borderColor: Colors.white),
                ]),
                CircleLayer(circles: [
                  for (final s in route.stops)
                    CircleMarker(
                      point: _ll(s.location),
                      radius: 3.5,
                      color: Colors.white,
                      borderColor: y.transit,
                      borderStrokeWidth: 2,
                    ),
                ]),
              ],
            ),
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: widget.onTap),
              ),
            ),
            Positioned(
              right: 8,
              bottom: 8,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black26)],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.open_in_full, size: 14, color: y.transit),
                      const SizedBox(width: 4),
                      Text(context.l10n.showOnMap,
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: y.transit)),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 8,
              bottom: 6,
              child: IgnorePointer(
                child: Text('© OpenStreetMap',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 9, color: Colors.black54)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
