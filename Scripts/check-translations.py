#!/usr/bin/env python3
"""Checks that every text passed to L("...") has a translation, that no
translation is left over, and that the placeholders match."""
import pathlib
import re
import sys

sources = pathlib.Path(__file__).parent.parent / "Sources" / "Sunmao"
LITERAL = r'"((?:[^"\\]|\\.)*)"'

used = set()
problems = []
for file in sources.rglob("*.swift"):
    if file.parent.name == "Localization":
        continue
    code = re.sub(r"^\s*//.*$", "", file.read_text(), flags=re.M)
    for match in re.finditer(r"\bL\(\s*(" + LITERAL + r")?", code):
        if match.group(1) is None:
            line = code[:match.start()].count("\n") + 1
            problems.append(f"{file.name}:{line}: L() needs a literal text")
        else:
            used.add(match.group(2))

for file in sorted((sources / "Localization").glob("*.swift")):
    if file.name == "Localization.swift":
        continue
    pairs = re.findall(LITERAL + r":\s*" + LITERAL, file.read_text())
    table = dict(pairs)
    problems += [f"{file.name}: twice: {text}" for text in table if sum(key == text for key, _ in pairs) > 1]
    problems += [f"{file.name}: missing: {text}" for text in sorted(used - table.keys())]
    problems += [f"{file.name}: unused: {text}" for text in sorted(table.keys() - used)]
    problems += [f"{file.name}: different number of %@: {text}"
                 for text, translation in table.items() if text.count("%@") != translation.count("%@")]

print("\n".join(problems) or f"{len(used)} texts, all translated")
sys.exit(bool(problems))
