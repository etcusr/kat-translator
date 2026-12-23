#!/usr/bin/env python3
"""Source contract for comparable setting rows, not a rendered layout test."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]


def check(root):
    errors = []
    count = 0
    for folder in ("shared/apple", "apps/ios", "apps/macos"):
        for path in (root / folder).rglob("*.swift"):
            if "tests" in path.relative_to(root).parts:
                continue
            lines = path.read_text().splitlines()
            for i, line in enumerate(lines):
                if not re.search(r"\bToggle\s*\(", line):
                    continue
                count += 1
                nearby = "\n".join(lines[i:i+7])
                # Comparable SwiftUI toggle controls have a semantic, dynamic
                # platform role. Captions, help, headings and result text are
                # deliberately not constrained by this rule.
                if ".font(AppPlatform.settingsRowFont)" not in nearby:
                    errors.append(f"{path.relative_to(root)}:{i+1}: settings row font absent")
    android = (root / "apps/android/app/src/main/java/org/openoffline/translator/android/KatApp.kt").read_text()
    for name, token in (
        ("ToggleRow", "Text(title, fontSize = KatType.settingsLabel"),
        ("SettingLabel", "Text(title, fontSize = KatType.settingsLabel"),
        ("AdditionalTranslationOptions", 'Text(tr("Дополнительно"), fontSize = KatType.settingsLabel'),
        ("SettingsLink", "SettingsCategoryIcon(id, icon)"),
    ):
        match = re.search(r"fun\s+(?:\w+\.)?" + name + r"\(", android)
        if not match:
            errors.append(f"Android {name}: shared control missing")
            continue
        start = match.start()
        next_fun = re.search(r"\n(?:@\w+(?:\([^\n]*\))?\s+)?(?:private |internal )?fun ", android[start+1:])
        block = android[start:start+1+next_fun.start()] if next_fun else android[start:]
        if token not in block:
            errors.append(f"Android {name}: shared settings typography/category style absent")
    if not count:
        errors.append("No Apple toggle controls found")
    return count, errors


if __name__ == "__main__":
    count, errors = check(ROOT)
    if errors:
        print("\n".join(errors), file=sys.stderr)
        raise SystemExit(1)
    print(f"PASS: {count} Apple toggle call sites and 4 Android shared settings controls")
