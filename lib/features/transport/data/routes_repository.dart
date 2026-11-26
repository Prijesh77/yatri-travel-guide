import '../../../core/data/json_source.dart';
import '../domain/route_network.dart';

/// Transport fare models and routes. Replace with an API-backed
/// implementation once real route data is available.
abstract interface class RoutesRepository {
  Future<RouteNetwork> getNetwork();
}

class JsonRoutesRepository implements RoutesRepository {
  /// [shapes] loads `route_shapes.json` (road paths). It is optional: without
  /// it, or if it fails to load, routes use straight lines and estimates.
  JsonRoutesRepository(this._loader, {this.shapes});
  final OfflineFirstJsonLoader _loader;
  final OfflineFirstJsonLoader? shapes;
  RouteNetwork? _cache;

  @override
  Future<RouteNetwork> getNetwork() async {
    if (_cache case final cached?) return cached;
    final loaded = await _loader.load();
    Map<String, dynamic>? shapesJson;
    try {
      shapesJson = (await shapes?.load())?.json;
    } on Object catch (_) {
      shapesJson = null;
    }
    return _cache = RouteNetwork.fromJson(loaded.json, shapes: shapesJson);
  }
}
