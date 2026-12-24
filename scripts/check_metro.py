"""Read-only check of the reviewed Sofia metro through two loopback forwards."""

import argparse
import datetime
import json
from urllib.request import urlopen
from zoneinfo import ZoneInfo


def fetch(port, path):
    with urlopen(f"http://127.0.0.1:{port}{path}", timeout=15) as response:
        return response.read()


def check(condition, message):
    if not condition:
        raise SystemExit(message)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--api-port", type=int, default=18080)
    parser.add_argument("--martin-port", type=int, default=13000)
    parser.add_argument("--date", type=datetime.date.fromisoformat,
                        default=datetime.datetime.now(ZoneInfo("Europe/Sofia")).date())
    args = parser.parse_args()
    stops = json.loads(fetch(args.api_port, "/api/metro/stops"))["features"]
    shapes = json.loads(fetch(args.api_port, "/api/metro/shapes"))["features"]
    check(len(stops) == 63 and len(shapes) == 8,
          f"Expected 63 line stops and 8 shapes, got {len(stops)} and {len(shapes)}")
    revision = stops[0]["properties"].get("revision", "")
    check(revision.isdecimal(), "Missing publication revision")
    for feature in stops + shapes:
        p = feature["properties"]
        check(p.get("revision") == revision, "Revision changed or missing. Repeat the check.")
        check(p.get("service_date") == str(args.date),
              f"Service date {p.get('service_date')} differs from {args.date}")
    ids = {s["properties"]["stop_id"] for s in stops}
    check(len(ids) == 50, f"Expected 50 distinct IDs, got {len(ids)}")
    tile = fetch(args.martin_port, f"/metro_network/8/144/94?revision={revision}")
    for line, count in {"M1": 16, "M2": 13, "M3": 15, "M4": 19}.items():
        line_stops = {s["properties"]["stop_id"] for s in stops if s["properties"]["line"] == line}
        check(len(line_stops) == count, f"Unexpected {line} stops {sorted(line_stops)}")
        if line == "M3":
            check({"M302", "M303", "M304"} <= line_stops, "Missing M3 extension")
        if line == "M4":
            check("M0" not in line_stops and "M1" in line_stops, "Check the M4 closure")
        paths = {s["properties"]["shape_id"] for s in shapes if s["properties"]["line"] == line}
        check(len(paths) == 2, f"Expected two {line} directions")
        check(f"metro_line_{line}".encode() in tile, f"Missing {line} in the Sofia tile")
    check(not fetch(args.martin_port, "/metro_network/8/144/94?revision=missing"),
          "Martin or its cache ignored the requested revision")
    print(f"Verified Sofia service {args.date}, revision {revision}, 50 stops, "
          f"8 directions, 4 tile layers ({len(tile)} bytes)")


if __name__ == "__main__":
    main()
