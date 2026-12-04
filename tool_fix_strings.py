from pathlib import Path

root = Path(__file__).resolve().parent / "lib"
n = 0

# Characters that break Dart single-quoted strings if unescaped.
# Replace common possessives/contractions with escaped forms.
possessives = [
    ("app's SHA", r"app\'s SHA"),
    ("today's readings", r"today\'s readings"),
    ("device's", r"device\'s"),
    ("user's", r"user\'s"),
    ("sensor's", r"sensor\'s"),
    ("doesn't", r"doesn\'t"),
    ("can't", r"can\'t"),
    ("won't", r"won\'t"),
    ("isn't", r"isn\'t"),
    ("wasn't", r"wasn\'t"),
    ("aren't", r"aren\'t"),
    ("Let's", r"Let\'s"),
    ("let's", r"let\'s"),
]

for path in root.rglob("*.dart"):
    text = path.read_text(encoding="utf-8")
    orig = text
    text = text.replace("â€¦", "...")
    text = text.replace("\u00e2\u20ac\u00a6", "...")
    text = text.replace("\u2026", "...")  # real ellipsis -> ascii
    for bad, good in possessives:
        text = text.replace(bad, good)
    # Avoid double-escaping
    text = text.replace(r"\\\'", r"\'")
    if text != orig:
        path.write_text(text, encoding="utf-8")
        n += 1
        print(path.relative_to(root))
print(f"fixed {n}")
