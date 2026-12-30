"""Exercise the CLI against small copies, independent of Xcode and node_modules."""

import json
from pathlib import Path
import re
import subprocess
import sys

import pytest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = {
    'server': ('condenser/purifier_html.py', 'label = "重试"'),
    'web': ('frontend/src/Login.tsx', 'const label = <button>重试</button>'),
    'ios': ('ios/Condenser/Login.swift', 'Text("Retry")'),
}


def check(root, surface, *args, expected=0):
    run = subprocess.run(
        [sys.executable, ROOT / 'scripts/i18n_check.py', '--surface', surface, *args],
        cwd=root,
        capture_output=True,
        text=True,
    )
    assert run.returncode == expected, run.stdout + run.stderr
    return run.stdout


def write(root, name, obj):
    path = root / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj, indent=2, ensure_ascii=False))


def unit(value):
    return {'stringUnit': {'state': 'translated', 'value': value}}


def catalogs(root, surface, defect=None):
    zh = {'retry': '重试', 'items_other': '{{count}} 条'}
    en = {'retry': 'Retry', 'items_one': '{{count}} item', 'items_other': '{{count}} items'}
    if defect == 'missing':
        del en['retry']
    if defect == 'placeholder':
        en['items_one'] = '{{n}} item'
    if defect == 'plural':
        del en['items_one']
    if defect == 'banned':
        zh['retry'] = '已存档'
    if defect == 'todo':
        zh.update(retry='Retry', brand='Hacker News', caption='评论 / 转发', lang='English')
    if surface == 'ios':
        entries = {k: {'localizations': {'zh-Hans': unit(v)}} for k, v in zh.items() if k != 'items_other'}
        if defect == 'todo':
            entries['retry']['localizations']['zh-Hans']['stringUnit']['state'] = 'needs_review'
        if 'retry' in en:
            entries['retry']['localizations']['en'] = unit(en['retry'])
        entries['items'] = {
            'localizations': {
                'zh-Hans': unit('%lld 条'),
                'en': {
                    'variations': {
                        'plural': {
                            k.split('_')[1]: unit(v.replace('{{count}}', '%1$lld').replace('{{n}}', '%@'))
                            for k, v in en.items()
                            if k.startswith('items_')
                        }
                    }
                },
            }
        }
        write(root, 'ios/Condenser/Localizable.xcstrings', {'strings': entries})
    else:
        for lang, data in [('zh', zh), ('en', en)]:
            name = (
                f'condenser/locales/{lang}.json' if surface == 'server' else f'frontend/src/locales/{lang}/common.json'
            )
            write(root, name, {'group': data})


@pytest.mark.parametrize('surface', SOURCE)
@pytest.mark.parametrize('defect', ['missing', 'placeholder', 'plural', 'banned', 'hardcoded'])
def test_detects_bad_catalog_or_source(tmp_path, surface, defect):
    catalogs(tmp_path, surface, defect)
    name, code = SOURCE[surface]
    if defect == 'hardcoded':
        (tmp_path / name).write_text('\n' + code)
    out = check(tmp_path, surface, '--langs', 'zh,en', expected=1)
    assert re.search(r'\.(json|xcstrings|py|tsx|swift):\d+: ' + defect, out), out
    if defect == 'hardcoded':
        assert f'{name}:2:' in out and code in out
    else:
        assert {'missing': '重试', 'placeholder': 'item', 'plural': 'items', 'banned': '已存档'}[defect] in out


@pytest.mark.parametrize('surface', SOURCE)
def test_valid_catalog_and_zh_only_todo(tmp_path, surface):
    catalogs(tmp_path, surface)
    assert not check(tmp_path, surface, '--langs', 'zh,en')
    catalogs(tmp_path, surface, 'todo')
    out = check(tmp_path, surface, '--langs', 'zh', '--todo')
    assert len(out.splitlines()) == 1 and 'Retry' in out and 'retry' in out


def test_apple_substitution_review_state_and_verbatim(tmp_path):
    en = unit('%1$@ has %#@items@')
    en['substitutions'] = {
        'items': {
            'argNum': 2,
            'formatSpecifier': 'lld',
            'variations': {'plural': {'one': unit('%lld item'), 'other': unit('%lld items')}},
        }
    }
    zh = unit('%@ 有 %lld 条')
    zh['stringUnit']['state'] = 'needs_review'
    write(
        tmp_path,
        'ios/Condenser/Localizable.xcstrings',
        {'strings': {'list': {'localizations': {'zh-Hans': zh, 'en': en}}}},
    )
    (tmp_path / SOURCE['ios'][0]).write_text(
        'Text(verbatim: "SpecialBrand").accessibilityIdentifier("feed.save") // 中文'
    )
    assert '有' in check(tmp_path, 'ios', '--todo')
    assert not check(tmp_path, 'ios')


def test_banned_can_be_deferred_during_migration(tmp_path):
    catalogs(tmp_path, 'web', 'banned')
    assert not check(tmp_path, 'web', '--skip-banned')


@pytest.mark.parametrize('surface', SOURCE)
def test_shipped_catalogs(surface):
    # Needs neither Xcode nor node_modules. English joins `--langs` when it is released.
    assert not check(ROOT, surface, '--langs', 'zh')


def test_missing_source_key(tmp_path):
    catalogs(tmp_path, 'server')
    (tmp_path / SOURCE['server'][0]).write_text("t('reader.missing')")
    assert 'missing zh reader.missing' in check(tmp_path, 'server', '--langs', 'zh', expected=1)


def test_chinese_caption_with_proper_name_and_variables_only(tmp_path):
    write(tmp_path, 'condenser/locales/zh.json', {'forward.hn': 'Hacker News · {{score}} · {{comments}}'})
    assert not check(tmp_path, 'server', '--todo')


def test_react_component_placeholders_must_survive_translation(tmp_path):
    write(tmp_path, 'frontend/src/locales/zh/auth.json', {'prompt': '为 <device/> 授权'})
    write(tmp_path, 'frontend/src/locales/en/auth.json', {'prompt': 'Authorize'})
    assert 'placeholder' in check(tmp_path, 'web', expected=1)


def test_server_checks_new_ui_modules_too(tmp_path):
    catalogs(tmp_path, 'server')
    (tmp_path / 'condenser/new_page.py').write_text("title = '重试'")
    assert 'new_page.py:1: hardcoded' in check(tmp_path, 'server', expected=1)
