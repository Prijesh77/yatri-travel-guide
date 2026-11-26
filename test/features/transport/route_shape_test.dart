import 'package:flutter_test/flutter_test.dart';
import 'package:yatri/core/geo/geo_point.dart';
import 'package:yatri/core/time/kathmandu_time.dart';
import 'package:yatri/features/transport/domain/journey_planner.dart';
import 'package:yatri/features/transport/domain/route_shape.dart';

import '../../helpers/fixtures.dart';

void main() {
  group('RouteShape', () {
    // An L-shaped road: 1 km north, then 1 km east (roughly).
    final shape = RouteShape(
      path: const [GeoPoint(27.70, 85.30), GeoPoint(27.709, 85.30), GeoPoint(27.709, 85.31)],
      stopKm: const [0, 1, 1.99],
    );

    test('between() cuts the road at both ends and keeps the corner', () {
      final part = shape.between(0.5, 1.5);
      expect(part.first.lat, closeTo(27.7045, 0.0005));
      expect(part.any((p) => p == const GeoPoint(27.709, 85.30)), isTrue);
      expect(part.last.lat, closeTo(27.709, 1e-9));
    });

    test('between() runs backwards for travel in the other direction', () {
      final forward = shape.between(0.2, 1.8);
      final back = shape.between(1.8, 0.2);
      expect(back.first, forward.last);
      expect(back.last, forward.first);
    });

    test('road distance is kept between 1x and 1.6x the straight line', () {
      expect(shape.roadKmBetween(0, 1, 0.9), closeTo(1.0, 1e-9)); // within range
      expect(shape.roadKmBetween(0, 1, 0.5), closeTo(0.8, 1e-9)); // capped at 1.6x
      expect(shape.roadKmBetween(0, 1, 1.2), closeTo(1.2, 1e-9)); // never below straight
    });
  });

  group('bundled route_shapes.json', () {
    final network = loadBundledNetwork(withShapes: true);

    test('every route has a road path that matches its stops', () {
      expect(network.shapes.keys, containsAll(network.routes.map((r) => r.id)));
      for (final route in network.routes) {
        final shape = network.shapes[route.id]!;
        expect(shape.stopKm, hasLength(route.stops.length), reason: route.id);
        // Starts and ends at (or very near) the end stops.
        expect(shape.path.first.distanceKmTo(route.stops.first.location), lessThan(0.6), reason: route.id);
        expect(shape.path.last.distanceKmTo(route.stops.last.location), lessThan(0.6), reason: route.id);
        // Stops are met in order along the road.
        for (var i = 1; i < shape.stopKm.length; i++) {
          expect(shape.stopKm[i], greaterThanOrEqualTo(shape.stopKm[i - 1] - 0.2), reason: '${route.id} stop $i');
        }
        // A plausible road length for the stops it links.
        var straight = 0.0;
        for (var i = 1; i < route.stops.length; i++) {
          straight += route.stops[i - 1].location.distanceKmTo(route.stops[i].location);
        }
        expect(shape.lengthKm, inInclusiveRange(straight * 0.9, straight * 2.2), reason: route.id);
      }
    });

    test('ride distances use the road, within the trusted range', () {
      final sajha1 = network.routes.firstWhere((r) => r.id == 'SAJ-01');
      var km = 0.0;
      for (var i = 1; i < sajha1.stops.length; i++) {
        final straight = sajha1.stops[i - 1].location.distanceKmTo(sajha1.stops[i].location);
        final seg = network.segmentKm(sajha1, i);
        expect(seg, inInclusiveRange(straight - 1e-9, straight * RouteShape.maxRoadFactor + 1e-9));
        km += seg;
      }
      // Lagankhel - Gongabu Buspark is about 14-15 km by road.
      expect(km, inInclusiveRange(13, 17.5));
    });

    test('journeys still plan with road distances', () {
      final planner = JourneyPlanner(network);
      final lagankhel = network.stops['lagankhel']!.location;
      final journeys = planner.plan(thamel, lagankhel, ktm(2026, 11, 19, 11));
      expect(journeys, isNotEmpty);
      expect(journeys.first.rides.first.km, greaterThan(3));
    });
  });
}
