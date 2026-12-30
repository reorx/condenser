"""Run from repo root: uv run scripts/i18n_check.py [--surface web] [--langs zh] [--todo].

Web English JSX/call sites are checked separately by i18next-cli lint.
--todo lists untranslated Chinese copy only. Normal checks fail on glossary
violations even during the initial move, so copy editors can find them.
"""

import argparse
import ast
from collections import defaultdict
from dataclasses import dataclass
import json
from pathlib import Path
import re

ROOTS = {
    'server': [Path('condenser')],
    'web': [Path('frontend/src')],
    'ios': [Path('ios/Condenser'), Path('ios/CondenserKit/Sources')],
}
HAN = re.compile('[\u3400-\u9fff]')
# kb/docs/glossary.md. Ambiguous terms like 评论, 转发 and Save need human review.
BANNED = (
    '判正',
    '判负',
    '信源',
    '信息源',
    '存档',
    '可能不适合你',
    '推荐依据与来源',
    '订阅站点',
    '取消订阅',
    '高亮评论',
    '条目评论',
    '全局语言偏好',
    '影子（不参与投票）',
    'Your Telegram channels, one timeline.',
    'Let in per day',
)
NAMES = {
    'Condenser',
    'Telegram',
    'Hacker News',
    'HN',
    'X',
    'RSS',
    'Atom',
    'OPML',
    'For You',
    'Following',
    'Vibe Reader',
    'FxEmbed',
    'pure.md',
    'AI Slop',
    'probe',
    'English',
    'Y',  # HN logo
}
VARIABLE = re.compile(r'\{\{\s*([\w.]+)\s*\}\}')
FORMAT = re.compile(r'%%|%(?:(\d+)\$)?([-+0-9.]*[hlzjtL]*[diuoxXfFeEgGcs@]|#@[\w.]+@)')


@dataclass(frozen=True)
class Entry:
    path: Path
    line: int
    value: str
    state: str = ''
    arguments: tuple = ()

    def report(self, reason):
        return f'{self.path}:{self.line}: {reason}: {self.value!r}'

    def placeholders(self):
        if self.path.suffix != '.xcstrings':
            tags = re.findall(r'</?\w+\s*/?>', self.value)
            return sorted(VARIABLE.findall(self.value) + [tag.replace(' ', '') for tag in tags])
        # Positional arguments may change order but must keep the same type.
        args = [m.groups() for m in FORMAT.finditer(self.value) if m[0] != '%%']
        substitutions = dict(self.arguments)
        return sorted(substitutions.get(fmt, (int(index or i), fmt)) for i, (index, fmt) in enumerate(args, 1))

    def todo(self):
        if self.path.suffix == '.xcstrings':
            return self.state != 'translated'
        plain = re.sub(r'</?\w+\s*/?>', '', VARIABLE.sub('', self.value)).strip(' ·—:：/()↗→')
        return not HAN.search(plain) and plain not in NAMES and re.search('[A-Za-z]', plain)


def leaves(tree, path=()):
    for key, value in tree.items():
        if isinstance(value, dict):
            yield from leaves(value, (*path, key))
        elif isinstance(value, str):
            yield (*path, key), value


def read_catalog(path, lang, catalog):
    # Follow serialized order (including comments/metadata) so even repeated
    # translations in different keys point to the right source line.
    src = path.read_text()
    tree = json.loads(src)
    positions = iter(re.finditer(r':\s*("(?:(?:\\.)|[^"\\])*")', src))
    apple = path.suffix == '.xcstrings'
    for parts, text in leaves(tree):
        pos = next(positions).start(1)
        entry = Entry(path, src.count('\n', 0, pos) + 1, text)
        if apple:
            if parts[0] != 'strings' or parts[-2:] != ('stringUnit', 'value'):
                continue
            _, key, _, locale, *rest = parts
            lang = 'zh' if locale in ('zh-Hans', 'zh') else locale
            loc = tree['strings'][key]['localizations'][locale]
            unit = loc
            for part in rest[:-1]:
                unit = unit[part]
            arguments = tuple(
                (f'#@{name}@', (spec['argNum'], spec['formatSpecifier']))
                for name, spec in loc.get('substitutions', {}).items()
            )
            entry = Entry(path, entry.line, text, unit.get('state', ''), arguments)
            if 'substitutions' in rest:
                key += '/' + rest[rest.index('substitutions') + 1]
            form = rest[rest.index('plural') + 1] if 'plural' in rest else ''
        else:
            key = '.'.join(parts)
            match = re.search('_(one|other)$', key)
            form = match[1] if match else ''
            if match:
                key = key[: match.start()]
        catalog[key][lang][form] = entry
    if apple:
        # A key with no localizations at all is also a missing translation.
        for key in tree['strings']:
            if not catalog[key]:
                line = src.count('\n', 0, src.index(json.dumps(key, ensure_ascii=False))) + 1
                catalog[key]['zh'][''] = Entry(path, line, '')


def catalogs(surface, langs):
    roots = ROOTS[surface]
    if surface == 'ios':
        for root in roots:
            for path in sorted(root.rglob('*.xcstrings')):
                yield [('', path)]
    elif surface == 'server':
        yield [(lang, roots[0] / 'locales' / f'{lang}.json') for lang in langs]
    else:
        base = roots[0] / 'locales'
        names = {p.name for lang in langs for p in (base / lang).glob('*.json')}
        for name in sorted(names):
            yield [(lang, base / lang / name) for lang in langs]


def check_key(key, translations, langs, todo):
    zh = translations['zh']
    if todo:
        for entry in zh.values():
            if entry.todo():
                yield entry.report(f'todo {key}')
        return
    original = next(entry for forms in translations.values() for entry in forms.values())
    reference = zh.get('other') or zh.get('') or original
    plural = any(any(translations[lang]) for lang in langs)
    for lang in langs:
        forms = translations[lang]
        # Named substitutions can exist on one side only. Their parent
        # string still has to agree on argument numbers and types.
        if not forms and original.path.suffix == '.xcstrings' and '/' in key:
            continue
        if not forms:
            yield original.report(f'missing {lang} {key}')
            continue
        expected = {'one', 'other'} if lang == 'en' else {'other'}
        # Swift uses a plain stringUnit for Chinese even if English varies.
        if (
            plural
            and set(forms) != expected
            and not (lang == 'zh' and original.path.suffix == '.xcstrings' and set(forms) == {''})
        ):
            yield next(iter(forms.values())).report(f'plural {lang} {key} requires {sorted(expected)}')
        for entry in forms.values():
            if not entry.value.strip():
                yield entry.report(f'missing {lang} {key}')
            if entry.placeholders() != reference.placeholders():
                yield entry.report(f'placeholder {lang} {key} expected {reference.placeholders()}')
            for term in BANNED:
                if term in entry.value:
                    yield entry.report(f'banned {term} in {key}')


# Swift and TypeScript share line/block comments. Preserve line numbers and
# quoted URLs while removing comments. English Swift checks target UI calls.
TOKENS = re.compile(
    r'//[^\n]*|/\*.*?\*/|""".*?"""|"(?:\\.|[^"\\\n])*"|'
    r"'(?:\\.|[^'\\\n])*'|" + r'\x60(?:\\.|[^\x60\\])*\x60',
    re.S,
)
SWIFT_UI = re.compile(
    r'\b(?:Text|Label|Button|Menu|Toggle|TextField|SecureField|Section|Picker|Tab|'
    r'Link|LabeledContent|ContentUnavailableView|navigationTitle|alert|confirmationDialog|'
    r'accessibility(?!Identifier)\w*|help)\(\s*#*"([^"]*)"'
)


def hardcoded(src, surface):
    code = TOKENS.sub(lambda m: '\n' * m[0].count('\n') if m[0].startswith('/') else m[0], src)
    for i, line in enumerate(code.splitlines(), 1):
        if HAN.search(line):
            yield i
    if surface == 'ios':
        for match in SWIFT_UI.finditer(code):
            literal = re.sub(r'\\\(.*?\)', '', match[1]).strip()
            if re.search('[A-Za-z]', literal) and literal not in NAMES:
                yield code.count('\n', 0, match.start(1)) + 1


def check_python(path, src, known):
    tree = ast.parse(src)
    docs = {n.value for n in ast.walk(tree) if isinstance(n, ast.Expr)}
    lines = src.splitlines()
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and node not in docs:
            # CJK ranges in text.py and ngram.py are tokenization patterns.
            if node.value in ('㐀-鿿぀-ヿ가-힯', '[㐀-鿿぀-ヿ가-힯]+'):
                continue
            if HAN.search(node.value) or re.search(r'>\s*[a-zA-Z]{2,}[^<{]*</', node.value):
                yield f'{path}:{node.lineno}: hardcoded: {lines[node.lineno - 1].strip()}'
        if (
            not isinstance(node, ast.Call)
            or not isinstance(node.func, ast.Name)
            or node.func.id != 't'
            or not node.args
        ):
            continue
        key = node.args[0]
        for literal in (key.body, key.orelse) if isinstance(key, ast.IfExp) else (key,):
            if isinstance(literal, ast.Constant) and literal.value not in known:
                yield f'{path}:{literal.lineno}: missing zh {literal.value}: {ast.get_source_segment(src, node)}'


def check_source(surface, known):
    glob = {'web': '*.ts*', 'server': '*.py', 'ios': '*.swift'}[surface]
    for root in ROOTS[surface]:
        for path in sorted(root.rglob(glob)):
            # LLM prompts are private instructions, not UI.
            if surface == 'server' and path.name in {'summary.py', 'hn_summary.py'}:
                continue
            if surface == 'web' and (
                set(path.parts) & {'preview', 'test', '__tests__'}
                or '.test.' in path.name
                or path.name.endswith('.d.ts')
            ):
                continue
            src = path.read_text()
            if surface == 'server':
                yield from check_python(path, src, known)
                continue
            found = sorted(set(hardcoded(src, surface)))
            if found:
                lines = src.splitlines()
                for i in found:
                    yield f'{path}:{i}: hardcoded: {lines[i - 1].strip()}'


def check(surface, langs, todo):
    known = set()
    for files in catalogs(surface, langs):
        catalog = defaultdict(lambda: defaultdict(dict))
        for lang, path in files:
            if path.exists():
                read_catalog(path, lang, catalog)
        known.update(catalog)
        for key, translations in catalog.items():
            yield from check_key(key, translations, langs, todo)
    if not known:
        yield f'{ROOTS[surface][0]}:1: missing {surface} catalogs'
    if not todo:
        yield from check_source(surface, known)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--surface', choices=ROOTS)
    parser.add_argument('--langs', choices=['zh', 'zh,en'], default='zh,en')
    parser.add_argument('--todo', action='store_true')
    parser.add_argument('--skip-banned', action='store_true', help='defer glossary checks during copy migration')
    args = parser.parse_args()
    failed = False
    for surface in [args.surface] if args.surface else ROOTS:
        for issue in check(surface, args.langs.split(','), args.todo):
            if args.skip_banned and ': banned ' in issue:
                continue
            print(issue)
            failed = True
    return int(failed and not args.todo)


if __name__ == '__main__':
    raise SystemExit(main())
