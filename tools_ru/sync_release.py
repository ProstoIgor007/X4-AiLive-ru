# -*- coding: utf-8 -*-
"""Синхронизирует релизный пакет 'Script for adding Russian localization' с рабочей папкой мода.

Что делает:
  1. пересобирает tools_ru/ru_patch/patches.json (make_patch.py);
  2. копирует файлы-носители из ui/addons/ai_influence_chat/ в tools_ru/ru_patch/files/;
  3. копирует tools_ru/installer.py -> apply_ru.py, tools_ru/installer.bat -> apply_ru.bat
     и tools_ru/ru_patch/ (без backup и last_run.log) в 'Script for adding Russian localization/';
  4. сверяет, что копии совпадают с оригиналами.

Запуск: py -X utf8 tools_ru/sync_release.py
"""

import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
CHAT = os.path.join(ROOT, 'ui', 'addons', 'ai_influence_chat')
PATCH = os.path.join(HERE, 'ru_patch')
INSTALLERS = (('installer.py', 'apply_ru.py'), ('installer.bat', 'apply_ru.bat'))
RELEASE = os.path.join(ROOT, 'Script for adding Russian localization')

CARRIERS = ('aic_ru.lua', 'aic_ru_dict.lua', 'aic_langprompt.lua', 'aic_ru_words.lua')


def copy_tree(src, dst, skip=()):
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    shutil.copytree(src, dst, ignore=shutil.ignore_patterns(*skip))


def main():
    # 1. patches.json
    mp = os.path.join(HERE, 'make_patch.py')
    if os.path.exists(mp):
        r = subprocess.run([sys.executable, '-X', 'utf8', mp], capture_output=True, text=True)
        print((r.stdout or '').strip())
        if r.returncode != 0:
            print((r.stderr or '').strip())
            return 1

    # 2. файлы-носители -> ru_patch/files
    files_dir = os.path.join(PATCH, 'files')
    os.makedirs(files_dir, exist_ok=True)
    for name in CARRIERS:
        src = os.path.join(CHAT, name)
        if not os.path.exists(src):
            print('НЕТ файла-носителя:', src)
            return 1
        shutil.copy2(src, os.path.join(files_dir, name))
    print('files:', ', '.join(CARRIERS))

    # 3. релизная папка
    os.makedirs(RELEASE, exist_ok=True)
    for src_name, dst_name in INSTALLERS:
        shutil.copy2(os.path.join(HERE, src_name), os.path.join(RELEASE, dst_name))
    copy_tree(PATCH, os.path.join(RELEASE, 'ru_patch'), skip=('backup', 'last_run.log'))
    print('release:', RELEASE)

    # 4. сверка
    bad = []
    for name in CARRIERS:
        a = os.path.join(CHAT, name)
        b = os.path.join(files_dir, name)
        c = os.path.join(RELEASE, 'ru_patch', 'files', name)
        for p in (b, c):
            if open(a, 'rb').read() != open(p, 'rb').read():
                bad.append(p)
    for src_name, dst_name in INSTALLERS:
        a = os.path.join(HERE, src_name)
        b = os.path.join(RELEASE, dst_name)
        if open(a, 'rb').read() != open(b, 'rb').read():
            bad.append(b)
    a = os.path.join(PATCH, 'patches.json')
    b = os.path.join(RELEASE, 'ru_patch', 'patches.json')
    if open(a, 'rb').read() != open(b, 'rb').read():
        bad.append(b)

    if bad:
        print('РАСХОЖДЕНИЯ:')
        for p in bad:
            print('  ', p)
        return 1
    print('OK: релизный пакет синхронизирован')
    return 0


if __name__ == '__main__':
    sys.exit(main())
