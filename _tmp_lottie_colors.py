import re

path = r"d:\Code\CGM\New app with node backend\Floter new app\assets\lottie\loading.json"
with open(path, encoding="utf-8") as f:
    s = f.read()

ks = re.findall(r'"k":\[([0-9.]+),([0-9.]+),([0-9.]+),([0-9.]+)\]', s)
uniq = sorted(set(ks))
print("total unique rgba-like", len(uniq))
for u in uniq:
    if all(float(x) <= 1.01 for x in u):
        r, g, b, a = (float(x) for x in u)
        print(f"rgb({int(r*255)},{int(g*255)},{int(b*255)}) a={a} raw={u}")
