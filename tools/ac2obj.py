#!/usr/bin/env python3
"""Turn a FlightGear AC3D aircraft into a clean OBJ: outside skin only, gear up, nose toward -z, y up.
usage: ac2obj.py in.ac out_dir name [extra-exclude-regex]"""
import math, os, re, sys

src, out_dir, name = sys.argv[1], sys.argv[2], sys.argv[3]
extra = sys.argv[4] if len(sys.argv) > 4 else None
DROP = re.compile(r"wheel|gear|strut|piston|cylinder|actuator|ram$|hub|flame|reheat|^fx$|panel|cockpit|cabin|seat|instr|gauge|throttle|"
                  r"^sw\.|switch|beacon|strobe|lts$|lt$|light|recog|nav|pilot|propblur|propdisc|roue|^axe|shock|arm[ul]$|damper|"
                  r"cargo_inside|^cube|surge|interior|inside|glare|placard|compass|bezel|handle|warning|^ap\.|circle|^plane\.|mstr|"
                  r"speedbrk|pitchwheel|reverser|lever|led\d|landing_cone|^o[flr]\w*door|fdeck|disk|^object$|baie$|trous", re.I)

lines = open(src, encoding="latin-1").read().split("\n")
pos = 0
materials = []
objects = []   # (name, texture, verts(world), surfaces[(mat, [(idx,u,v)])])

def parse(parent_loc):
    global pos
    while pos < len(lines) and not lines[pos].startswith("OBJECT"): pos += 1
    if pos >= len(lines): return
    pos += 1
    nm, tex, loc, verts, surfs, kids = "", None, list(parent_loc), [], [], 0
    while pos < len(lines):
        t = lines[pos].split()
        if not t: pos += 1; continue
        k = t[0]
        if k == "name": nm = lines[pos][5:].strip().strip('"'); pos += 1
        elif k == "data": pos += 2 if int(t[1]) > 0 else 1
        elif k == "texture": tex = os.path.basename(lines[pos][8:].strip().strip('"')); pos += 1
        elif k == "loc": loc = [parent_loc[i] + float(t[i + 1]) for i in range(3)]; pos += 1
        elif k == "numvert":
            n = int(t[1])
            for i in range(n):
                v = lines[pos + 1 + i].split()
                verts.append((float(v[0]) + loc[0], float(v[1]) + loc[1], float(v[2]) + loc[2]))
            pos += n + 1
        elif k == "numsurf":
            n = int(t[1]); pos += 1
            for _ in range(n):
                flags = int(lines[pos].split()[1], 16); pos += 1
                mat = 0
                if lines[pos].startswith("mat"): mat = int(lines[pos].split()[1]); pos += 1
                r = int(lines[pos].split()[1]); pos += 1
                refs = []
                for i in range(r):
                    a = lines[pos + i].split(); refs.append((int(a[0]), float(a[1]), float(a[2])))
                pos += r
                if flags & 0xF == 0 and r >= 3: surfs.append((mat, refs))
        elif k == "kids":
            kids = int(t[1]); pos += 1; break
        else: pos += 1
    if verts and surfs: objects.append((nm, tex, verts, surfs))
    for _ in range(kids): parse(loc)

for l in lines:
    if l.startswith("MATERIAL"):
        m = re.search(r"rgb ([\d.e-]+) ([\d.e-]+) ([\d.e-]+).*trans ([\d.e-]+)", l)
        materials.append(tuple(float(x) for x in m.groups()))
while pos < len(lines) and not lines[pos].startswith("OBJECT"): pos += 1
parse([0, 0, 0])

keep = [o for o in objects if not DROP.search(o[0]) and not (extra and re.search(extra, o[0], re.I))
        and not (o[1] or "").startswith("transparent")]
keep = [o for o in keep if all(materials[s[0]][3] < 0.5 for s in o[3][:1])]
conv = lambda v: (-v[2], v[1], v[0])          # AC (x back, y up, z right) -> (x right, y up, z back)
allv = [conv(v) for o in keep for v in o[2]]
mn = [min(v[i] for v in allv) for i in range(3)]; mx = [max(v[i] for v in allv) for i in range(3)]
c = [(mn[i] + mx[i]) / 2 for i in range(3)]

os.makedirs(out_dir, exist_ok=True)
obj = open(os.path.join(out_dir, name + ".obj"), "w"); mtl = open(os.path.join(out_dir, name + ".mtl"), "w")
obj.write(f"mtllib {name}.mtl\n")
seen = {}; vo = 1; to = 1
for nm, tex, verts, surfs in keep:
    vs = [conv(v) for v in verts]; vs = [(v[0] - c[0], v[1] - c[1], v[2] - c[2]) for v in vs]
    normals = [[0.0, 0.0, 0.0] for _ in vs]; tris = []
    for mat, refs in surfs:
        for i in range(1, len(refs) - 1):
            tri = (refs[0], refs[i], refs[i + 1])
            a, b, d = (vs[r[0]] for r in tri)
            u = [b[j] - a[j] for j in range(3)]; w = [d[j] - a[j] for j in range(3)]
            n = [u[1]*w[2]-u[2]*w[1], u[2]*w[0]-u[0]*w[2], u[0]*w[1]-u[1]*w[0]]
            for r in tri:
                for j in range(3): normals[r[0]][j] += n[j]
            tris.append((mat, tri))
    obj.write(f"o {re.sub(r'[^A-Za-z0-9_.]', '_', nm) or 'part'}\n")
    for v in vs: obj.write("v %.4f %.4f %.4f\n" % v)
    for n in normals:
        l = math.sqrt(sum(x * x for x in n)) or 1
        obj.write("vn %.4f %.4f %.4f\n" % (n[0] / l, n[1] / l, n[2] / l))
    cur = None; tc = 0
    for mat, tri in tris:
        key = (tex, mat)
        if key not in seen:
            seen[key] = f"m{len(seen)}"
            r, g, b, _ = materials[mat]
            mtl.write(f"newmtl {seen[key]}\nKd {1 if tex else r:.3f} {1 if tex else g:.3f} {1 if tex else b:.3f}\n" + (f"map_Kd {tex}\n" if tex else "") + "\n")
        if seen[key] != cur: cur = seen[key]; obj.write(f"usemtl {cur}\n")
        for r in tri: obj.write("vt %.5f %.5f\n" % (r[1], r[2]))
        obj.write("f " + " ".join(f"{vo + r[0]}/{to + tc + i}/{vo + r[0]}" for i, r in enumerate(tri)) + "\n")
        tc += 3
    vo += len(vs); to += tc
print(name, "parts kept", len(keep), "of", len(objects), "| size (span, height, length): %.1f %.1f %.1f" % tuple(mx[i] - mn[i] for i in range(3)),
      "| textures:", sorted({o[1] for o in keep if o[1]}))
