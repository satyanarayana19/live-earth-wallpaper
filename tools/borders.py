# GeoJSON -> compact binary: [u32 rings] then per ring [u32 count, u8 startsPolygon+pad(4)] [i16 lon*180, i16 lat*360]...
import json, struct, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
rings = []
for f in d["features"]:
    g = f["geometry"]
    if not g: continue
    polys = [g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]
    for poly in polys:
        for i, r in enumerate(poly):
            pts = []
            for c in r:
                q = (round(max(-180, min(180, c[0])) * 180), round(max(-90, min(90, c[1])) * 360))
                # drop points closer than ~0.02 degrees; far below one pixel
                if not pts or abs(q[0]-pts[-1][0]) > 3 or abs(q[1]-pts[-1][1]) > 6: pts.append(q)
            if len(pts) >= 3: rings.append((i == 0, pts))
with open(sys.argv[2], "wb") as o:
    o.write(struct.pack("<I", len(rings)))
    for first, pts in rings:
        o.write(struct.pack("<II", len(pts), int(first)))
        for a, b in pts: o.write(struct.pack("<hh", a, b))
print(len(d["features"]), "countries", len(rings), "rings", sum(len(p) for _, p in rings), "points")
