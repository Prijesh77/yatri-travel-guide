import 'package:flutter_test/flutter_test.dart';
import 'package:yatri/features/transport/domain/route_shape.dart';

// No file access here, so this also runs compiled to JavaScript:
//   flutter test --platform chrome test/features/transport/polyline_test.dart
// That matters: on the web `~` is unsigned 32-bit, which once broke decoding.
void main() {
  test('decodes the reference example', () {
    // From Google's "Encoded Polyline Algorithm Format" documentation.
    final points = decodePolyline('_p~iF~ps|U_ulLnnqC_mqNvxq`@');
    expect(points, hasLength(3));
    expect(points[0].lat, closeTo(38.5, 1e-9));
    expect(points[0].lng, closeTo(-120.2, 1e-9));
    expect(points[1].lat, closeTo(40.7, 1e-9));
    expect(points[1].lng, closeTo(-120.95, 1e-9));
    expect(points[2].lat, closeTo(43.252, 1e-9));
    expect(points[2].lng, closeTo(-126.453, 1e-9));
  });

  test('decodes a real Lalitpur road path (steps in every direction)', () {
    // The first 40 points of SAJ-01 in assets/data/route_shapes.json.
    final points = decodePolyline(r'wtzgDyswgOCj@?FAFCFMRo@l@_DnBOHMD[FS?uCw@]GM?M?UFYHWJSLCDINIJIRq@~AaAzBs@dBITe@jA]x@IRWr@Sn@Or@Ol@_@tBMbAIbAAPG~@');
    expect(points, hasLength(40));
    expect(points.first.lat, closeTo(27.66684, 1e-9));
    expect(points.first.lng, closeTo(85.32301, 1e-9));
    expect(points.last.lat, closeTo(27.67205, 1e-9));
    expect(points.last.lng, closeTo(85.31633, 1e-9));
    for (final p in points) {
      expect(p.lat, inInclusiveRange(27.666, 27.673));
      expect(p.lng, inInclusiveRange(85.316, 85.324));
    }
  });
}
