#!/usr/bin/env python3
"""Check repository Markdown links and explicit current source/tool paths."""
import os
from pathlib import Path
import re
import sys
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent
# Git metadata and generated products are not maintained documentation.
IGNORED = {'.git', 'build', 'node_modules', '.venv'}
DOCS = []
for directory, dirs, files in os.walk(ROOT, followlinks=False):
    dirs[:] = [name for name in dirs if name not in IGNORED]
    DOCS.extend(Path(directory) / name for name in files if name.endswith('.md'))
DOCS.sort()
REQUIRED = ['README.md', 'AGENTS.md', 'docs/BUILD.md', 'docs/VERIFICATION.md', 'docs/PRIVACY.md']
SOURCE_PATH = re.compile(r'`((?:tools|src|tests)/[A-Za-z0-9_./-]+)`')
LINK = re.compile(r'(?<!!)\[[^\]]+\]\(([^\s)]+)\)')


def problems_for(path):
    body = path.read_text(errors='replace')
    problems = []
    for ref in set(SOURCE_PATH.findall(body)):
        if not (ROOT / ref).exists():
            problems.append(f'references {ref}, which does not exist')
    for ref in set(LINK.findall(body)):
        if re.match(r'[A-Za-z][A-Za-z0-9+.-]*:', ref) or ref.startswith('#'):
            continue
        target = unquote(ref.split('#', 1)[0])
        if target and not (path.parent / target).exists():
            problems.append(f'links to {ref}, which does not exist')
    return problems


def main():
    problems = [f'{name}: required document is missing'
                for name in REQUIRED if not (ROOT / name).is_file()]
    problems += [f'{path.relative_to(ROOT)}: {problem}'
                for path in DOCS for problem in problems_for(path)]
    if problems:
        for problem in problems:
            print('PROBLEM', problem)
        return 1
    print(f'{len(DOCS)} documents: local links and current source/tool paths exist')
    return 0


if __name__ == '__main__':
    sys.exit(main())
