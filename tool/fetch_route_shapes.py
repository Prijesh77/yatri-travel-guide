#!/usr/bin/env python3
"""Fetch a road-following path for every bus route in assets/data/routes.json.

The app uses these paths to draw routes along the roads (instead of straight
lines between stops) and for ride distances, which set fares and times.

How it works, per route (the same idea as GTFS shapes):

1. Ask OSRM how far each stop is from the nearest road. Stop positions in the
   data pack are approximate; a stop that is off the road would pull the path
   into side streets, so only stops within SNAP_OK_M of a road are used to
   steer the path.
2. Route through the first and last stop plus well-placed stops about every
   VIA_SPACING_KM, adding any well-placed stop the path still misses.
3. Record where each stop falls along the path ("stopKm"), searching forward
   from the previous stop so loop routes that pass a place twice work.

Run it again after the routes change (tool/import_transport.py):

    python tool/fetch_route_shapes.py
    python tool/fetch_route_shapes.py --osrm https://your-osrm-server

The default server is the public OSRM demo, which allows light use only:
2-6 requests per route, a second apart. Data: (c) OpenStreetMap contributors,
ODbL. Standard library only.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import math
import os
import ssl
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ROUTES = ROOT / "assets" / "data" / "routes.json"
OUT = ROOT / "assets" / "data" / "route_shapes.json"

VIA_SPACING_KM = 2.0
SNAP_OK_M = 60  # stops this close to a road may steer the path
MISS_KM = 0.3  # a well-placed stop further than this from the path becomes a via
MAX_PASSES = 4
REPORT_OFF_M = 300


def haversine_km(a: tuple[float, float], b: tuple[float, float]) -> float:
    lat1, lng1 = map(math.radians, a)
    lat2, lng2 = map(math.radians, b)
    h = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lng2 - lng1) / 2) ** 2
    return 2 * 6371.0088 * math.asin(math.sqrt(h))


def decode_polyline(encoded: str, precision: int) -> list[tuple[float, float]]:
    factor = 10**precision
    coords, index, lat, lng = [], 0, 0, 0
    while index < len(encoded):
        for which in (0, 1):
            shift, result = 0, 0
            while True:
                b = ord(encoded[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20:
                    break
            delta = ~(result >> 1) if result & 1 else result >> 1
            if which == 0:
                lat += delta
            else:
                lng += delta
        coords.append((lat / factor, lng / factor))
    return coords


def encode_polyline(coords: list[tuple[float, float]], precision: int = 5) -> str:
    factor = 10**precision
    out, prev_lat, prev_lng = [], 0, 0
    for lat, lng in coords:
        ilat, ilng = round(lat * factor), round(lng * factor)
        for delta in (ilat - prev_lat, ilng - prev_lng):
            value = ~(delta << 1) if delta < 0 else delta << 1
            while value >= 0x20:
                out.append(chr((0x20 | (value & 0x1F)) + 63))
                value >>= 5
            out.append(chr(value + 63))
        prev_lat, prev_lng = ilat, ilng
    return "".join(out)


class Osrm:
    def __init__(self, server: str, delay: float) -> None:
        self.server = server.rstrip("/")
        self.delay = delay
        cafile = os.environ.get("SSL_CERT_FILE") or os.environ.get("REQUESTS_CA_BUNDLE")
        self.context = ssl.create_default_context(cafile=cafile) if cafile else ssl.create_default_context()
        self.requests = 0

    def route(self, points: list[tuple[float, float]], *, full: bool) -> dict:
        coords = ";".join(f"{lng:.6f},{lat:.6f}" for lat, lng in points)
        overview = "full&geometries=polyline6" if full else "false"
        url = f"{self.server}/route/v1/driving/{coords}?overview={overview}&continue_straight=false"
        request = urllib.request.Request(url, headers={"User-Agent": "yatri-travel-guide route-shape tool"})
        for attempt in range(4):
            try:
                with urllib.request.urlopen(request, timeout=60, context=self.context) as response:
                    data = json.load(response)
                if data.get("code") != "Ok":
                    raise RuntimeError(f"OSRM: {data.get('code')} {data.get('message', '')}")
                self.requests += 1
                time.sleep(self.delay)
                return data
            except Exception as error:  # noqa: BLE001 - retried, then re-raised
                if attempt == 3:
                    raise
                wait = 2 * (attempt + 1)
                print(f"  retrying in {wait}s ({error})", file=sys.stderr)
                time.sleep(wait)
        raise AssertionError("unreachable")


def project_forward(
    path: list[tuple[float, float]], cum: list[float], point: tuple[float, float], start_km: float
) -> tuple[float, float]:
    """(distance from path in km, position along path in km), searching from start_km on."""
    kx = 111.32 * math.cos(math.radians(point[0]))
    ky = 110.57
    px, py = point[1] * kx, point[0] * ky
    best = (math.inf, start_km)
    for i in range(len(path) - 1):
        if cum[i + 1] < start_km - 0.15:
            continue
        ax, ay = path[i][1] * kx, path[i][0] * ky
        bx, by = path[i + 1][1] * kx, path[i + 1][0] * ky
        dx, dy = bx - ax, by - ay
        length = dx * dx + dy * dy
        t = 0.0 if length == 0 else max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / length))
        d = math.hypot(px - (ax + t * dx), py - (ay + t * dy))
        along = cum[i] + t * (cum[i + 1] - cum[i])
        # Take the first close match along the path: a loop route passes
        # some places twice and the stop belongs to the first pass.
        if best[0] < 0.12:
            break
        if d < best[0]:
            best = (d, along)
    return best


def shape_for(osrm: Osrm, ids: list[str], stops: dict[str, dict]) -> dict:
    points = [(stops[i]["lat"], stops[i]["lng"]) for i in ids]
    snaps = [w["distance"] for w in osrm.route(points, full=False)["waypoints"]]
    well_placed = [s <= SNAP_OK_M for s in snaps]

    via = {0, len(ids) - 1}
    since_last = 0.0
    for i in range(1, len(ids) - 1):
        since_last += haversine_km(points[i - 1], points[i])
        if since_last >= VIA_SPACING_KM and well_placed[i]:
            via.add(i)
            since_last = 0.0

    for _ in range(MAX_PASSES):
        order = sorted(via)
        route = osrm.route([points[i] for i in order], full=True)["routes"][0]
        path = decode_polyline(route["geometry"], 6)
        cum = [0.0]
        for a, b in zip(path, path[1:]):
            cum.append(cum[-1] + haversine_km(a, b))
        projected = []
        start = 0.0
        for p in points:
            off, along = project_forward(path, cum, p, start)
            projected.append((off, along))
            start = along
        missed = [i for i, (off, _) in enumerate(projected) if off > MISS_KM and i not in via and well_placed[i]]
        if not missed:
            break
        via.add(max(missed, key=lambda i: projected[i][0]))

    return {
        "km": round(cum[-1], 3),
        "path": encode_polyline(path),
        "stopKm": [round(along, 3) for _, along in projected],
        "offM": [round(off * 1000) for off, _ in projected],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--osrm", default="https://router.project-osrm.org", help="OSRM server base URL")
    parser.add_argument("--delay", type=float, default=1.1, help="seconds between requests")
    args = parser.parse_args()

    network = json.loads(ROUTES.read_text(encoding="utf-8"))
    stops = {s["id"]: s for s in network["stops"]}
    osrm = Osrm(args.osrm, args.delay)
    shapes: dict[str, dict] = {}
    far_stops: list[str] = []

    for n, route in enumerate(network["routes"], 1):
        ids = route["stops"]
        shape = shape_for(osrm, ids, stops)
        straight = sum(haversine_km((stops[a]["lat"], stops[a]["lng"]), (stops[b]["lat"], stops[b]["lng"])) for a, b in zip(ids, ids[1:]))
        print(f"[{n}/{len(network['routes'])}] {route['id']:8} {shape['km']:5.1f} km road, {straight:5.1f} km straight")
        for stop_id, off in zip(ids, shape["offM"]):
            if off > REPORT_OFF_M:
                far_stops.append(f"{route['id']}: {stop_id} is {off} m from the path")
        shapes[route["id"]] = shape

    out = {
        "version": 1,
        "generated": dt.date.today().isoformat(),
        "routesVersion": network.get("version", 0),
        "source": "Road paths computed with OSRM from OpenStreetMap data (© OpenStreetMap contributors, ODbL).",
        "routes": shapes,
    }
    OUT.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"\nWrote {len(shapes)} route paths to {OUT.relative_to(ROOT)} ({osrm.requests} requests)")
    if far_stops:
        print(f"\n{len(far_stops)} stops are more than {REPORT_OFF_M} m from their route's path; check their coordinates:")
        for line in far_stops:
            print("  " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
