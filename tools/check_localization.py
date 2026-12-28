#!/usr/bin/env python3
"""Verify source keys and translated printf placeholders match both tables."""
import json, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLE = os.path.join(ROOT, 'src/FrameLit/Resources/en.lproj/Localization.strings')
ZH_TABLE = os.path.join(ROOT, 'src/FrameLit/Resources/zh-Hans.lproj/Localization.strings')
PRINTF_PLACEHOLDER = re.compile(
    r'%(?:[0-9]+\$)?[-+#0 ]*(?:[0-9]+|\*)?(?:\.(?:[0-9]+|\*))?'
    r'(?:hh|h|ll|l|L|z|t|j)?[@diuoxXfFeEgGaAcCsSp%]'
)

def read_table(path):
    raw = subprocess.run(['/usr/bin/plutil', '-convert', 'json', '-o', '-', path],
                         capture_output=True, text=True)
    if raw.returncode != 0:
        raise ValueError(raw.stderr.strip())
    return json.loads(raw.stdout)

def main():
    try:
        table = read_table(TABLE)
        zh_table = read_table(ZH_TABLE)
    except (ValueError, json.JSONDecodeError) as error:
        print('cannot read a localization table:', error)
        return 1

    missing_zh = sorted(set(table) - set(zh_table))
    extra_zh = sorted(set(zh_table) - set(table))
    if missing_zh or extra_zh:
        print('English and Simplified Chinese keys do not match:')
        for key in missing_zh:
            print('  missing zh-Hans:', key)
        for key in extra_zh:
            print('  extra zh-Hans:', key)
        return 1

    placeholder_mismatches = []
    for key, english in table.items():
        english_placeholders = sorted(PRINTF_PLACEHOLDER.findall(english))
        chinese_placeholders = sorted(PRINTF_PLACEHOLDER.findall(zh_table[key]))
        if english_placeholders != chinese_placeholders:
            placeholder_mismatches.append((key, english_placeholders, chinese_placeholders))
    if placeholder_mismatches:
        print('printf placeholders differ between English and Simplified Chinese:')
        for key, english_placeholders, chinese_placeholders in placeholder_mismatches:
            print(f'  {key}: en={english_placeholders}, zh-Hans={chinese_placeholders}')
        return 1

    used = set()
    for root, _, files in os.walk(os.path.join(ROOT, 'src/FrameLit')):
        for name in files:
            if not name.endswith('.swift'):
                continue
            src = open(os.path.join(root, name), errors='replace').read()
            used |= set(re.findall(r'Localization\.string\("([^"]+)"\)', src))
            used |= set(re.findall(r'Localization\.format\("([^"]+)"', src))

    # Interpolated keys ("...\($0.rawValue)") cannot be resolved statically;
    # the enums they iterate are checked by the unit suite instead.
    dynamic = {k for k in used if '\\(' in k}
    used -= dynamic

    missing = sorted(k for k in used if k not in table)
    if missing:
        print(f'{len(missing)} referenced key(s) absent from the shipping table:')
        for k in missing:
            print('  ', k)
        return 1
    print(f'all {len(used)} referenced keys resolve; en and zh-Hans contain '
          f'the same {len(table)} keys with matching placeholders '
          f'({len(dynamic)} interpolated key pattern(s) checked by the unit suite)')
    return 0

if __name__ == '__main__':
    sys.exit(main())
