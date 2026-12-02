import re, pathlib, collections
import sys
dirs = sys.argv[1:] or ['lib/presentation', 'lib/core/ui', 'lib/core/l10n', 'lib/domain']
lit = re.compile(r"(?<![\w$])'((?:[^'\\n]|\.){4,})'")
issues = collections.defaultdict(list)
vocab = collections.Counter()
def ui_like(s):
    return ' ' in s and re.search(r'[A-Za-z]{3}', s) and not re.match(r'^[a-z_./:]+$', s) and not s.startswith(('package:', 'http', '/', 'assets')) and 'Key(' not in s
for d in dirs:
    for f in pathlib.Path(d).rglob('*.dart'):
        for i, line in enumerate(f.read_text(encoding='utf-8').split('\n'), 1):
            st = line.strip()
            if st.startswith(('//', '///', 'import', 'export', '@')) or 'debugPrint' in line or 'DiagLog' in line or 'Key(' in line: continue
            prev = None
            while prev != line:
                prev = line; line = re.sub(r'\$\{[^{}]*\}', 'NN', line)
            line = re.sub(r'\$[A-Za-z_][A-Za-z0-9_.]*', 'NN', line)
            for m in lit.finditer(line):
                s = m.group(1)
                if not ui_like(s): continue
                loc = f'{f.as_posix()}:{i}'
                checks = [
                    ('double space', '  ' in s.replace('\n', ' ')),
                    ('space before punctuation', re.search(r' [,.!?:;](\s|$)', s)),
                    ('repeated word', re.search(r'\b(\w+) \1\b', s, re.I) and not re.search(r'\b(\d+|ha|no|bye|very|had|that) \1\b', s, re.I)),
                    ('lowercase "i" pronoun', re.search(r"(^|\s)i(\s|'m|'ll|'ve)", s)),
                    ('ALL CAPS word (>=5)', re.search(r'\b[A-Z]{5,}\b', s) and not re.search(r'\b(COROUTE|ASTC|HTTPS|OPTIONS|NORMAL|SAFETY|ACTIVE|ENDED)\b', s)),
                    ('multiple !', s.count('!') > 1),
                    ('three dots (use …)', '...' in s),
                    ('missing space after punctuation', re.search(r'[a-z][,.;:][A-Za-z]{2}', s) and not re.search(r'\b(e\.g|i\.e|vs\.|\w+\.(com|in|space|org|dart|png|js|json|html)|co\.in)', s)),
                    ('trailing space', s.endswith(' ') and not s.endswith(': ')),
                    ('raw placeholder', re.search(r'\b(TODO|FIXME|lorem|xxx|placeholder text)\b', s, re.I)),
                    ('jargon', re.search(r'\b(null|undefined|exception|payload|socket|api|json|http|ws)\b', s, re.I)),
                ]
                for name, hit in checks:
                    if hit: issues[name].append((loc, s[:110]))
                for w in re.findall(r"\b(e-?mail|log ?in|sign ?in|sign ?up|log ?out|sign ?out|ok|okay|wifi|wi-fi|gps|sos|whatsapp|whats app|cancel|dismiss|km/h|kmph|kms?)\b", s, re.I):
                    vocab[w] += 1
for name, lst in sorted(issues.items(), key=lambda x: -len(x[1])):
    print(f'## {name}: {len(lst)}')
    for loc, s in lst[:int(__import__('os').environ.get('N','15'))]: print(f'   {loc}  "{s}"')
print('## vocabulary variants'); print(dict(vocab.most_common()))
