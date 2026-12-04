from pathlib import Path

root = Path(__file__).resolve().parent / "lib"
n = 0
# Mojibake produced when UTF-8 em dash was decoded as Windows-1252 then saved.
repls = {
    "\u00e2\u20ac\u201d": "\u2014",  # â€" -> —
    "\u00e2\u20ac\u201c": "\u2014",
    "\u00e2\u20ac\u2013": "\u2013",  # â€“ -> –
    "\u00e2\u20ac\u2122": "'",  # â€™
    "\u00e2\u20ac\u02dc": "'",
    "\u00e2\u20ac\u0153": '"',
    "\u00e2\u20ac\u009d": '"',
}
for path in root.rglob("*.dart"):
    text = path.read_text(encoding="utf-8")
    orig = text
    for bad, good in repls.items():
        text = text.replace(bad, good)
    if text != orig:
        path.write_text(text, encoding="utf-8")
        n += 1
        print(f"fixed {path.relative_to(root)}")
print(f"count {n}")
