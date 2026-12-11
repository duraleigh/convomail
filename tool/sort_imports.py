# Puts each file's own (relative) imports back in A-to-Z order.
# usage: python tool/sort_imports.py <files...>   (no files: every file in lib/)
import io, re, glob, os, sys

files = sys.argv[1:] or [f.replace(os.sep, '/') for f in glob.glob('lib/**/*.dart', recursive=True)]
changed = 0
for f in files:
    if f.endswith('.g.dart'):
        continue
    s = io.open(f, encoding='utf-8').read()
    lines = s.split('\n')
    idx = [i for i, l in enumerate(lines) if re.match(r"^import '(?!dart:|package:)[^']+'.*;\s*$", l)]
    if len(idx) < 2:
        continue
    # only when they form one unbroken block
    if idx[-1] - idx[0] + 1 != len(idx):
        continue
    block = [lines[i] for i in idx]
    key = lambda l: re.match(r"^import '([^']+)'", l).group(1)
    srt = sorted(block, key=key)
    if srt != block:
        lines[idx[0]:idx[-1] + 1] = srt
        io.open(f, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines))
        changed += 1
print('sorted', changed)
