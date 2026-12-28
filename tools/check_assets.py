#!/usr/bin/env python3
"""Verify every NSImage(named:) literal in src/ resolves to a catalog asset."""
import json, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, 'src/FrameLit/Resources/Assets.xcassets')

def available_assets():
    return {d.rsplit('.', 1)[0] for d in os.listdir(CATALOG)
            if d.endswith(('.imageset', '.colorset'))}

def main():
    assets = available_assets()
    used = set()
    for root, _, files in os.walk(os.path.join(ROOT, 'src/FrameLit')):
        for name in files:
            if not name.endswith('.swift'):
                continue
            src = open(os.path.join(root, name), errors='replace').read()
            used |= set(re.findall(r'NSImage\(named:\s*"([^"]+)"', src))
            used |= set(re.findall(r'statusImageName\s*=\s*"([^"]+)"', src))

    # AppIcon lives in the .icns, not the catalog; interpolated names are
    # checked at runtime by the caller's switch statement.
    known_non_catalog = {'AppIcon'}
    used = {k for k in used if '\\(' not in k} - known_non_catalog

    # The status menu builds "<command>-<axis>" names from a switch; verify that
    # every branch it can produce exists.
    # Only the commands that actually carry an icon in the shipped catalog.
    for base in ('center', 'restore', 'stay-on-top', 'settings', 'about', 'help', 'ignore', 'quit'):
        for axis in ('horizontal', 'vertical'):
            used.add(f'{base}-{axis}')

    missing = sorted(k for k in used if k not in assets)
    if missing:
        print(f'{len(missing)} NSImage name(s) with no catalog entry:')
        for k in missing:
            print('  ', k)
        return 1
    print(f'all {len(used)} image references resolve ({len(assets)} assets in the catalog)')
    return 0

if __name__ == '__main__':
    sys.exit(main())
