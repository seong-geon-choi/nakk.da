"""한반도 남쪽 육지 경계(해안선) 데이터를 Dart 상수 파일로 만든다.

원본: Natural Earth 1:10m land + minor islands (퍼블릭 도메인)
  https://github.com/nvkelso/natural-earth-vector/tree/master/geojson
사용: python -I tools/build_korea_land.py ne_10m_land.geojson ne_10m_minor_islands.geojson
출력: lib/features/memo/data/korea_land_data.dart
"""
import json
import pathlib
import sys

from shapely.geometry import box, shape
from shapely.ops import unary_union

# 남한 전역 + 서해5도·울릉도·독도. 이 범위 밖 좌표는 판정하지 않는다(Dart 쪽 kLandBox와 같게).
BBOX = (124.0, 32.8, 132.0, 38.9)  # 서, 남, 동, 북
TOL = 0.002  # 간략화 허용 오차(도) ≈ 200m
SCALE = 10000  # 좌표 정수화(1e-4도 ≈ 11m)

clip = box(*BBOX)
geoms = []
for path in sys.argv[1:]:
    data = json.loads(pathlib.Path(path).read_text(encoding="utf-8"))
    for f in data["features"]:
        g = shape(f["geometry"])
        if g.intersects(clip):
            geoms.append(g.intersection(clip))
land = unary_union(geoms).simplify(TOL, preserve_topology=True)

rings = []
polys = land.geoms if land.geom_type == "MultiPolygon" else [land]
for p in polys:
    if p.is_empty or p.area < 1e-7:
        continue
    for ring in [p.exterior, *p.interiors]:
        pts = list(ring.coords)
        flat = []
        for x, y in pts:
            flat += [round(x * SCALE), round(y * SCALE)]
        rings.append(flat)

out = pathlib.Path(__file__).resolve().parent.parent / "lib/features/memo/data/korea_land_data.dart"
lines = [
    "// 자동 생성 파일 — tools/build_korea_land.py로 다시 만든다. 직접 고치지 말 것.",
    "// 원본: Natural Earth 1:10m land + minor islands (퍼블릭 도메인), "
    f"범위 {BBOX}, 간략화 {TOL}도.",
    "// 각 고리 = [경도*1e4, 위도*1e4, ...] (마지막 점 = 첫 점).",
    "",
    f"const kLandScale = {SCALE};",
    f"const kLandBox = ({BBOX[0]}, {BBOX[1]}, {BBOX[2]}, {BBOX[3]}); // 서, 남, 동, 북",
    "",
    "const List<List<int>> kKoreaLandRings = [",
]
for r in rings:
    lines.append("  [" + ",".join(map(str, r)) + "],")
lines.append("];")
out.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
print(f"rings={len(rings)} points={sum(len(r) for r in rings)//2} bytes={out.stat().st_size}")
