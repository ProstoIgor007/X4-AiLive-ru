#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
AiLive — установщик русской локализации (RU).

Скрипт кладётся в корень мода AiLive (рядом с content.xml и ui.xml) вместе с папкой ru_patch.
Он добавляет в мод перевод интерфейса и несколько дополнительных правок:

  * четыре файла-носителя: aic_ru_dict.lua, aic_ru.lua, aic_langprompt.lua, aic_ru_words.lua;
  * подключение в ui.xml;
  * вкладку PROMPTS в SETTINGS > OTHER и настройку языка ответов нейросети;
  * фикс окна первичного чата (необязательный патч).

Порядок работы:
  1. проверяет, что это папка мода AiLive;
  2. находит якоря в исходниках (до любых изменений);
  3. если якорь не найден или неоднозначен — НИЧЕГО не меняет и сообщает, где расхождение;
  4. делает резервную копию затрагиваемых файлов в ru_patch/backup/<дата-время>/;
  5. применяет патчи (повторный запуск безопасен: уже применённое пропускается);
  6. проверяет результат (файлы, подключения, словарь, отсутствие русского текста
     в исходниках мода, синтаксис Lua через lupa, если он установлен);
  7. при любой ошибке проверки откатывает всё из резервной копии.

Запуск:
    py -X utf8 apply_ru.py
    py -X utf8 apply_ru.py --root "D:\\...\\x4_ai_influence"
    py -X utf8 apply_ru.py --dry-run          # только проверить, ничего не менять
    py -X utf8 apply_ru.py --skip-chat-fix    # не ставить фикс окна чата
    py -X utf8 apply_ru.py --rollback         # откатить последний запуск
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
PATCH_DIR = HERE / "ru_patch"
PATCH_JSON = PATCH_DIR / "patches.json"
BACKUP_ROOT = PATCH_DIR / "backup"
LOG_PATH = PATCH_DIR / "last_run.log"

REQUIRED_ROOT = ("content.xml", "ui.xml", "ui/addons/ai_influence_chat")
CYR = re.compile(r"[\u0400-\u04FF]")
# Patches that on purpose add Russian words to the mod code (the governor reader hears Russian
# orders). Their Cyrillic is subtracted from the "no Russian text in the mod sources" check.
CYR_OK_PATCHES = {"uix_gov_ru", "uix_gov_ru_update", "market_ru_words", "uix_ru_orders",
                  # localization03: Russian readers for the battle order and the doctrine document
                  "uix_plan_ru", "doc_ru_lower", "doc_ru_add", "doc_ru_fence_norm", "doc_ru_clause",
                  "doc_ru_fenceplace", "doc_ru_override",
                  # localization03: an order JSON the model wrote into the reply text
                  "uix_orders_in_text", "uix_orders_strip", "uix_orders_from_reply"}

_log_lines: list[str] = []


class PatchError(Exception):
    """Ошибка, из-за которой установка невозможна."""


def log(msg: str = "") -> None:
    _log_lines.append(msg)
    try:
        print(msg)
    except UnicodeEncodeError:
        print(msg.encode("ascii", "replace").decode("ascii"))


def save_log() -> None:
    try:
        PATCH_DIR.mkdir(parents=True, exist_ok=True)
        LOG_PATH.write_text("\n".join(_log_lines) + "\n", encoding="utf-8")
    except OSError:
        pass


def set_paths(root: Path) -> None:
    """Резервные копии и журнал живут в папке мода (или рядом со скриптом, если он внутри мода)."""
    global BACKUP_ROOT, LOG_PATH
    if root.resolve() == HERE:
        BACKUP_ROOT = PATCH_DIR / "backup"
        LOG_PATH = PATCH_DIR / "last_run.log"
    else:
        base = root / "ru_patch"
        BACKUP_ROOT = base / "backup"
        LOG_PATH = base / "last_run.log"


# ---------------------------------------------------------------------------------------------- files
def read_text(path: Path) -> tuple[str, bool, bool]:
    """Текст файла с переводом строк к \\n, флаг CRLF и флаг BOM."""
    raw = path.read_bytes()
    bom = raw.startswith(b"\xef\xbb\xbf")
    if bom:
        raw = raw[3:]
    text = raw.decode("utf-8")
    crlf = "\r\n" in text
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    return text, crlf, bom


def write_text(path: Path, text: str, crlf: bool, bom: bool) -> None:
    if crlf:
        text = text.replace("\n", "\r\n")
    data = text.encode("utf-8")
    if bom:
        data = b"\xef\xbb\xbf" + data
    path.write_bytes(data)


# ---------------------------------------------------------------------------------------------- patches
def apply_one(text: str, p: dict) -> str:
    kind = p["kind"]

    if kind in ("insert_before", "insert_after", "replace"):
        anchor = p["anchor"]
        n = text.count(anchor)
        if n != 1:
            raise PatchError(
                f'якорь найден {n} раз(а), нужен ровно один раз. '
                f'Искали: {anchor[:120]!r}'
            )
        if kind == "insert_before":
            return text.replace(anchor, p["content"] + anchor, 1)
        if kind == "insert_after":
            # insert_after: content begins with a newline and does not end with one
            return text.replace(anchor, anchor + p["content"], 1)  # content starts with a newline
        return text.replace(anchor, p["content"], 1)

    if kind == "regex_replace":
        pat = re.compile(p["pattern"], re.M)
        m = pat.search(text)
        if not m:
            raise PatchError(
                f'шаблон не найден: {p["pattern"]!r}. '
                f'Нужная строка, скорее всего, переписана автором мода.'
            )
        if p.get("skip_if_contains") and p["skip_if_contains"] in m.group(0):
            return text  # уже применено
        need = p.get("require_contains")
        if need and need not in m.group(0):
            raise PatchError(
                f'в найденном фрагменте нет {need!r}: {m.group(0)[:160]!r}'
            )
        return pat.sub(p["repl"], text, count=1)

    raise PatchError(f"неизвестный тип патча: {kind}")


def find_root(arg_root: str | None) -> Path:
    root = Path(arg_root).resolve() if arg_root else HERE
    if not root.is_dir():
        raise PatchError(f"папка не найдена: {root}")
    missing = [r for r in REQUIRED_ROOT if not (root / r).exists()]
    if missing:
        raise PatchError(
            "это не папка мода AiLive: не хватает " + ", ".join(missing) +
            f"\n  (проверено: {root})"
        )
    return root


# ---------------------------------------------------------------------------------------------- rollback
def rollback_from(bdir: Path, root: Path, manifest: dict) -> None:
    for rel in manifest.get("modified", []):
        src = bdir / rel
        if src.exists():
            dst = root / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)
    for rel in manifest.get("created", []):
        p = root / rel
        if p.exists():
            p.unlink()


def rollback_last(root: Path) -> int:
    dirs = sorted(
        d for d in BACKUP_ROOT.glob("*")
        if d.is_dir() and (d / "manifest.json").exists()
    )
    if not dirs:
        log("Резервных копий нет — откатывать нечего.")
        return 1
    bdir = dirs[-1]
    manifest = json.loads((bdir / "manifest.json").read_text(encoding="utf-8"))
    rollback_from(bdir, root, manifest)
    log(f"Откат выполнен из {bdir}")
    log(f"  восстановлено файлов: {len(manifest.get('modified', []))}")
    log(f"  удалено новых файлов: {len(manifest.get('created', []))}")
    return 0


# ---------------------------------------------------------------------------------------------- checks
def check_result(root: Path, data: dict, patches: list, planned: dict, originals: dict) -> list[str]:
    problems: list[str] = []

    # 1. файлы-носители на месте
    for f in data["files"]:
        dst = root / f["dst"]
        if not dst.exists():
            problems.append(f'не установлен файл: {f["dst"]}')
        elif dst.stat().st_size == 0:
            problems.append(f'пустой файл: {f["dst"]}')

    # 2. ui.xml подключает все три модуля
    ui_path = root / "ui.xml"
    if ui_path.exists():
        ui_text = ui_path.read_text(encoding="utf-8", errors="replace")
        for name in ("aic_ru.lua", "aic_ru_dict.lua", "aic_langprompt.lua"):
            if name not in ui_text:
                problems.append(f"ui.xml: нет подключения {name}")
    else:
        problems.append("ui.xml не найден")

    # 3. маркеры вставок на месте
    for p in patches:
        marker = p.get("marker")
        if not marker:
            continue
        path = root / p["file"]
        if not path.exists():
            problems.append(f'файл не найден: {p["file"]}')
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        if marker not in text:
            problems.append(f'{p["file"]}: нет маркера {marker!r} (патч {p["id"]})')

    # 4. словарь читается и не пуст
    dict_path = root / "ui/addons/ai_influence_chat/aic_ru_dict.lua"
    if dict_path.exists():
        d = dict_path.read_text(encoding="utf-8", errors="replace")
        n = len(re.findall(r'^\s*\["[^\n]*"\]\s*=', d, re.M))
        if n < 6000:
            problems.append(f"словарь: записей {n}, ожидалось не меньше 6000")
        else:
            log(f"  словарь: {n} записей")

    # 5. в изменённых исходниках мода не появилось русского текста
    allowed_cyr: dict[str, int] = {}
    for p in patches:
        if p.get("id") in CYR_OK_PATCHES and p["file"] in planned:
            allowed_cyr[p["file"]] = allowed_cyr.get(p["file"], 0) + len(CYR.findall(p.get("content", "")))
    for rel, (new_text, _crlf, _bom) in planned.items():
        before = originals.get(rel, "")
        if len(CYR.findall(new_text)) > len(CYR.findall(before)) + allowed_cyr.get(rel, 0):
            problems.append(
                f"{rel}: в исходник мода добавлен русский текст "
                f"(это меняет логику, а не только интерфейс)"
            )

    # 6. синтаксис Lua (если установлен lupa)
    try:
        import lupa  # type: ignore
    except ImportError:
        log("  lupa не установлен — синтаксическая проверка Lua пропущена")
        return problems
    try:
        L = lupa.LuaRuntime()
        for f in data["files"]:
            src = root / f["dst"]
            if not src.exists():
                continue
            try:
                L.compile(src.read_text(encoding="utf-8"))
            except Exception as e:  # noqa: BLE001
                problems.append(f'{f["dst"]}: ошибка синтаксиса Lua: {e}')
    except Exception as e:  # noqa: BLE001
        log(f"  синтаксическая проверка Lua не выполнена: {e}")
    return problems


# ---------------------------------------------------------------------------------------------- main
def run(root: Path, dry_run: bool, skip_chat_fix: bool) -> int:
    if not PATCH_JSON.exists():
        raise PatchError(f"не найден {PATCH_JSON} — папка ru_patch лежит не рядом со скриптом?")
    data = json.loads(PATCH_JSON.read_text(encoding="utf-8"))

    patches = []
    for p in data["patches"]:
        if skip_chat_fix and p.get("group") == "chat-fix":
            log(f'  - {p["id"]}: пропущен (--skip-chat-fix)')
            continue
        patches.append(p)

    # --- предпроверка: применяем в памяти, ничего не пишем
    log("1. Проверка якорей в исходниках мода...")
    planned: dict[str, tuple[str, bool, bool]] = {}
    originals: dict[str, str] = {}
    errors: list[str] = []
    warnings: list[str] = []
    applied: list[str] = []
    chat_status: str | None = None

    for p in patches:
        rel = p["file"]
        path = root / rel
        if not path.exists():
            msg = f'[{p["id"]}] файл не найден: {rel}'
            if p.get("required", True):
                errors.append(msg)
            else:
                warnings.append(msg + " — пропущено")
            continue
        if rel not in planned:
            text, crlf, bom = read_text(path)
            planned[rel] = (text, crlf, bom)
            originals[rel] = text
        text, crlf, bom = planned[rel]
        marker = p.get("marker")
        if marker and marker in text:
            log(f'  = {p["id"]}: уже применено ({rel})')
            if p.get("group") == "chat-fix":
                chat_status = "уже был"
            continue
        try:
            new_text = apply_one(text, p)
        except PatchError as e:
            msg = f'[{p["id"]}] {rel}: {e}'
            if p.get("required", True):
                errors.append(msg)
            else:
                warnings.append(msg + " — пропущено (необязательный патч)")
                if p.get("group") == "chat-fix":
                    chat_status = "не применён (см. предупреждения)"
            continue
        if new_text == text:
            log(f'  = {p["id"]}: без изменений ({rel})')
            continue
        planned[rel] = (new_text, crlf, bom)
        applied.append(p["id"])
        if p.get("group") == "chat-fix":
            chat_status = "установлен"
        log(f'  + {p["id"]}: {rel}')

    for w in warnings:
        log("  ! " + w)

    if errors:
        log("")
        log("ОШИБКА: исходники не совпадают с ожидаемыми. Изменения НЕ вносились.")
        for e in errors:
            log("  ! " + e)
        log("")
        log("Что делать: автор мода, скорее всего, переписал это место. Нужно обновить")
        log("якорь в ru_patch/patches.json (поле anchor/pattern) под новую версию.")
        return 1

    # --- файлы-носители: проверяем наличие исходников в ru_patch/files
    for f in data["files"]:
        src = PATCH_DIR / f["src"]
        if not src.exists():
            log(f'ОШИБКА: нет файла перевода {src}')
            return 1

    # --- есть ли что менять
    files_to_copy = []
    for f in data["files"]:
        src = PATCH_DIR / f["src"]
        dst = root / f["dst"]
        if dst.exists() and dst.read_bytes() == src.read_bytes():
            log(f'  = {f["id"]}: уже установлен ({f["dst"]})')
            continue
        files_to_copy.append(f)

    if not applied and not files_to_copy:
        log("")
        log("Всё уже установлено — изменений не требуется.")
    else:
        if dry_run:
            log("")
            log(f"DRY-RUN: было бы изменено файлов: {len(planned)}, скопировано: {len(files_to_copy)}")
            log("Изменения не записаны.")
            return 0

        # --- бэкап + запись
        log("")
        log("2. Резервная копия и запись...")
        ts = time.strftime("%Y%m%d-%H%M%S")
        bdir = BACKUP_ROOT / ts
        bdir.mkdir(parents=True, exist_ok=True)
        manifest = {"timestamp": ts, "modified": [], "created": []}

        try:
            for rel, (text, crlf, bom) in planned.items():
                path = root / rel
                if path.exists() and text != originals.get(rel):
                    orig = bdir / rel
                    orig.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(path, orig)
                    manifest["modified"].append(rel)
                    write_text(path, text, crlf, bom)
                    log(f'  записан {rel}')
            for f in files_to_copy:
                src = PATCH_DIR / f["src"]
                dst = root / f["dst"]
                dst.parent.mkdir(parents=True, exist_ok=True)
                if dst.exists():
                    orig = bdir / f["dst"]
                    orig.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(dst, orig)
                    manifest["modified"].append(f["dst"])
                else:
                    manifest["created"].append(f["dst"])
                shutil.copy2(src, dst)
                log(f'  установлен {f["dst"]}')
            (bdir / "manifest.json").write_text(
                json.dumps(manifest, ensure_ascii=False, indent=1), encoding="utf-8"
            )
        except OSError as e:
            log(f"ОШИБКА записи: {e}")
            log("Откат...")
            rollback_from(bdir, root, manifest)
            return 2

    # --- проверка результата
    log("")
    log("3. Проверка результата...")
    problems = check_result(root, data, patches, planned, originals)
    if problems:
        log("")
        log("ПРОВЕРКА НЕ ПРОЙДЕНА — откат изменений...")
        if not dry_run and BACKUP_ROOT.exists():
            dirs = sorted(
                d for d in BACKUP_ROOT.glob("*")
                if d.is_dir() and (d / "manifest.json").exists()
            )
            if dirs:
                bdir = dirs[-1]
                manifest = json.loads((bdir / "manifest.json").read_text(encoding="utf-8"))
                rollback_from(bdir, root, manifest)
                log(f"  откат выполнен из {bdir}")
        for p in problems:
            log("  ! " + p)
        return 2

    log("")
    log("ГОТОВО. Русская локализация установлена.")
    log("  • перевод интерфейса: aic_ru_dict.lua + aic_ru.lua")
    log("  • язык ответов нейросети: SETTINGS > OTHER > PROMPTS")
    log("  • фикс окна чата: " + ("пропущен (--skip-chat-fix)" if skip_chat_fix else (chat_status or "не применён")))
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(
        description="Установщик русской локализации для мода AiLive (X4 Foundations)."
    )
    ap.add_argument("--root", default=None,
                    help="корень мода (по умолчанию — папка, где лежит скрипт)")
    ap.add_argument("--dry-run", action="store_true",
                    help="только проверить якоря, ничего не менять")
    ap.add_argument("--skip-chat-fix", action="store_true",
                    help="не применять необязательный фикс окна первичного чата")
    ap.add_argument("--rollback", action="store_true",
                    help="откатить последний успешный запуск из ru_patch/backup")
    args = ap.parse_args(argv)

    try:
        root = find_root(args.root)
    except PatchError as e:
        log(str(e))
        save_log()
        return 1

    log(f"Папка мода: {root}")
    set_paths(root)
    try:
        if args.rollback:
            rc = rollback_last(root)
            save_log()
            return rc
        rc = run(root, args.dry_run, args.skip_chat_fix)
    except PatchError as e:
        log("ОШИБКА: " + str(e))
        rc = 1
    except Exception as e:  # noqa: BLE001
        log(f"НЕОЖИДАННАЯ ОШИБКА: {e}")
        rc = 3
    save_log()
    log(f"Журнал: {LOG_PATH}")
    return rc


if __name__ == "__main__":
    sys.exit(main())
