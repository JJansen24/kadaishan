"""Build the offline prefecture lookup using shapely 2.1+. No media is read.
Run python tool/build_places.py <source directory>. Input files: {adcode}.json
from DataV.GeoAtlas https://geo.datav.aliyun.com/areas_v3/bound/{adcode}_full.json
The 1st level lookup remains authoritative. This simplified index is only a
hint for grouping nearby photos, not suitable for displaying a map.
"""
import json
from pathlib import Path
import sys
from shapely import get_parts, make_valid
from shapely.geometry import shape

areas = {
    11:'北京',12:'天津',13:'河北',14:'山西',15:'内蒙古',21:'辽宁',22:'吉林',23:'黑龙江',
    31:'上海',32:'江苏',33:'浙江',34:'安徽',35:'福建',36:'江西',37:'山东',41:'河南',
    42:'湖北',43:'湖南',44:'广东',45:'广西',46:'海南',50:'重庆',51:'四川',52:'贵州',
    53:'云南',54:'西藏',61:'陕西',62:'甘肃',63:'青海',64:'宁夏',65:'新疆',81:'香港',82:'澳门'
}

def build(source):
    groups = {}
    for code, area in areas.items():
        features = json.loads((source / f'{code}0000.json').read_bytes())['features']
        for feature in features:
            name = feature['properties']['name']
            if not name or not feature.get('geometry'):
                continue
            if name.endswith('市') and len(name)>2 and name != '吉林市':
                name = name[:-1]
            if name.endswith('自治州'):
                name = next((x for x in ['西双版纳','巴音郭楞','博尔塔拉','克孜勒苏'] if name.startswith(x)), name[:2])
            region = make_valid(shape(feature['geometry'])).simplify(.0025, preserve_topology=True)
            rings = []
            for polygon in get_parts(region):
                if polygon.geom_type != 'Polygon':
                    continue
                for ring in [polygon.exterior, *polygon.interiors]:
                    coords = [round(v*10000) for p in ring.coords for v in p[:2]]
                    rings.append([round(v*10000) for v in ring.bounds] + coords)
            if rings:
                groups.setdefault(area, {}).setdefault(name, []).extend(rings)
    return groups

if __name__ == '__main__':
    places = build(Path(sys.argv[1]))
    assert len(places) == len(areas)
    path = Path(__file__).resolve().parents[1] / 'assets' / 'places.json'
    path.write_text(json.dumps(places, ensure_ascii=False, separators=(',',':'))+'\n',encoding='utf-8', newline='\n')
    print(sum(map(len, places.values())), path.stat().st_size)
