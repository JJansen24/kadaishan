"""Generate the offline lookup table with pyshp 3 and shapely 2.

From app/, run python tool/build_regions.py ne_10m_admin_1_states_provinces.zip
Source: https://naturalearth.s3.amazonaws.com/10m_cultural/ne_10m_admin_1_states_provinces.zip
"""
import json
from collections import defaultdict
from pathlib import Path
import sys

import shapefile
from shapely import get_parts, unary_union
from shapely.geometry import shape


def build(source):
    groups = defaultdict(list)
    names = {"TWN": "台湾", "MAC": "澳门", "HKG": "香港"}
    with shapefile.Reader(str(source)) as reader:
        for record in reader.iterRecords():
            code = record["adm0_a3"]
            if code not in names and code != "CHN":
                continue
            name = names.get(code, record["name_zh"][:2])
            if record["name_zh"][:3] in {"黑龙江", "内蒙古"}:
                name = record["name_zh"][:3]
            if record["iso_3166_2"] == "CN-X01~":
                name = "海南"
            groups[name].append(shape(reader.shape(record.oid).__geo_interface__))
    if len(groups) != 34:
        raise ValueError("Expected 34 groups. Check the Natural Earth v5.1.1 input.")

    output = {}
    for name, geometries in groups.items():
        geometry = unary_union(geometries).simplify(.004, preserve_topology=True)
        rings = []
        for polygon in get_parts(geometry):
            for ring in [polygon.exterior, *polygon.interiors]:
                bounds = [round(c * 10000) for c in ring.bounds]
                coords = [round(v * 10000) for p in ring.coords for v in p[:2]]
                rings.append(bounds + coords)
        output[name] = rings
    return json.dumps(output, separators=(",", ":"), ensure_ascii=False) + "\n"


if __name__ == "__main__":
    path = Path(__file__).resolve().parents[1] / "assets" / "regions.json"
    path.write_text(build(sys.argv[1]), encoding="utf-8", newline="\n")
