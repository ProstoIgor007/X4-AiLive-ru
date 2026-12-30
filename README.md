# Russian localization of the AiLive mod

Russian localization of the AiLive mod (**AiLive 3.8.6 RC1 — Love Takes Time**, `x4_ai_influence`) for **X4: Foundations**.

Translated user interface and an installer script that applies the translation to the original mod.

The mod itself belongs to its author **Moshine** ([KennyG1990/AiLive](https://github.com/KennyG1990/AiLive)).
This repository contains only the Russian translation by the Nirosystem team: no gameplay logic is changed, the mod keeps working exactly as in the original — only the interface text is translated.

## What is translated

- The whole in-game UI: settings, hub, boards, orders, notifications, tooltips, search (the translation dictionary currently contains approximately 6,900 entries.).
- Corps board ("Orders of the day", "Corps log", "In Memoriam"), ranks, promotions and awards.
- Diplomacy, politics, war ledger, contracts, news, chat windows and dialogue sidebars.
- **Getting started / THE GUIDE**: the nine "Your first days" tasks, the guide pages, "In plain words" (the terms), and the new **WORDS-SCRIPTS** page that explains how to give orders in plain Russian words.
- **Your people** and companions: roles, traits, captions.
- **MOD GUIDE** button in THE WORLD: opens the GUIDE tab right on "THE GUIDE".
- The AI itself answers in Russian: `SETTINGS > OTHER > PROMPTS` holds the system prompt (reset button included).
- Installer fixes for the chat window (message backgrounds, Back button closing the whole conversation).

## What's new in this release (02)

- The GUIDE tab is fully translated: "Your first days" (9 tasks), the 15 guide pages and "In plain words".
- New 16th guide page **WORDS-SCRIPTS** — the main Russian word commands the mod understands (market, orders, governor, etc.).
- New **MOD GUIDE** button in THE WORLD, under "Getting started": opens the guide itself, not the last selected view.
- "In plain words": the definitions of WARNO, FRAGO, INTENT, MAIN EFFORT and RULES OF ENGAGEMENT are translated.
- "Your people" and companions: roles, traits and captions are translated.
- Mod notifications are translated.
- The installer now copies 4 translation files and applies 45 patches (6 required + 39 optional).

## Install

### Option A — ready-to-use mod folder

1. Install and launch **Nirosystem** (https://nirosystem.site/download). The mod can interact with Nirosystem.
2. Copy the `x4_ai_influence` folder into `<Steam>/steamapps/common/X4 Foundations/extensions/`.
   Keep the folder name exactly `x4_ai_influence` — it is the extension ID.
3. Start X4, make sure **Extensions** shows "x4 AiLive" enabled, load a game, open a comm with any NPC and choose **Speak to AI**.

### Option B — apply the translation to a fresh original mod

1. Download the original mod from [KennyG1990/AiLive](https://github.com/KennyG1990/AiLive).
2. Copy the contents of [`Script for adding Russian localization/`](Script%20for%20adding%20Russian%20localization) into the mod folder (next to `content.xml`).
3. Run `apply_ru.bat` (or `py -X utf8 apply_ru.py --root "<X4 folder>\extensions\x4_ai_influence"`).
   - The script checks every anchor first. If something does not match, nothing is written and the mismatching patch is reported.
   - `--dry-run` — check only; `--rollback` — restore the previous state from the backup.

See [`Script for adding Russian localization/README.md`](Script%20for%20adding%20Russian%20localization/README.md) and `COMPATIBILITY.md` for details.

## Repository layout

| Path | Purpose |
| --- | --- |
| `ui/`, `md/`, `aiscripts/`, `libraries/`, `t/`, `lua3p/`, `content.xml`, `ui.xml` | the mod with the translation applied |
| `Script for adding Russian localization/` | installer + translation files for new versions of the original mod |
| `tools_ru/` | translation sources, dictionary builder, tests (optional, not needed to play) |

## Credits and licence

- Original mod: **Moshine** — [github.com/KennyG1990/AiLive](https://github.com/KennyG1990/AiLive).
- Russian translation: the work of the Nirosystem team.

---

# AiLive — русская локализация

Русская локализация мода AiLive (**AiLive 3.8.6 RC1 — Love Takes Time**, `x4_ai_influence`) для **X4: Foundations**.

Переведённый интерфейс и установщик, который вносит перевод в оригинальный мод.

Сам мод принадлежит его автору **Moshine** ([KennyG1990/AiLive](https://github.com/KennyG1990/AiLive)).
В этом репозитории — только русский перевод от команды Nirosystem: логика игры не меняется, мод работает так же, как оригинал, переведён только текст интерфейса.

## Что переведено

- Весь интерфейс в игре: настройки, хаб, доски, приказы, уведомления, подсказки, поиск (словарь перевода сейчас содержит ≈6900 записей).
- «Корпус»: «Приказы дня», «Журнал корпуса», «Памятник», звания, повышения и награды.
- Дипломатия, власть, военный журнал, контракты, новости, окна чата и боковая информация в диалогах.
- **«Руководство»**: девять задач «Первые дни», страницы руководства, «Простыми словами» (термины) и новая страница **«СЛОВА-СКРИПТЫ»** — как отдавать приказы обычными русскими словами.
- **«Ваши люди»** и спутники: роли, черты, подписи.
- Кнопка **«РУКОВОДСТВО ПО МОДУ»** в разделе МИР: открывает вкладку «Руководство» сразу на самом руководстве.
- Нейросеть отвечает по-русски: промт лежит в `НАСТРОЙКИ > ПРОЧЕЕ > ПРОМТЫ` (там же кнопка сброса).
- Исправления установщика для окна чата (фон сообщений, кнопка «Назад» закрывает весь диалог).

## Что нового в версии 02

- Вкладка «Руководство» переведена полностью: «Первые дни» (9 задач), 15 страниц руководства и «Простыми словами».
- Новая 16-я страница руководства **«СЛОВА-СКРИПТЫ»** — основные русские слова-команды, которые понимает мод (рынок, приказы, губернатор и т. д.).
- Новая кнопка **«РУКОВОДСТВО ПО МОДУ»** в разделе МИР под «Начало работы»: открывает само руководство, а не последний выбранный подвид.
- «Простыми словами»: переведены определения WARNO, FRAGO, INTENT, MAIN EFFORT и RULES OF ENGAGEMENT.
- «Ваши люди» и спутники: переведены роли, черты и подписи.
- Уведомления мода переведены.
- Установщик копирует 4 файла-носителя перевода и вносит 45 правок (6 обязательных + 39 необязательных).

## Установка

### Вариант А — готовая папка мода

1. Установите и запустите **Nirosystem** (https://nirosystem.site/download). Мод может взаимодействовать с Nirosystem.
2. Скопируйте папку `x4_ai_influence` в `<Steam>/steamapps/common/X4 Foundations/extensions/`.
   Имя папки должно быть ровно `x4_ai_influence` — это ID расширения.
3. Запустите X4, проверьте, что в «Расширениях» включён «x4 AiLive», загрузите игру, откройте связь с любым NPC и выберите **«Поговорить с ИИ»**.

### Вариант Б — наложить перевод на свежий оригинальный мод

1. Скачайте оригинальный мод с [KennyG1990/AiLive](https://github.com/KennyG1990/AiLive).
2. Скопируйте содержимое папки [`Script for adding Russian localization/`](Script%20for%20adding%20Russian%20localization) в папку мода (рядом с `content.xml`).
3. Запустите `apply_ru.bat` (или `py -X utf8 apply_ru.py --root "<папка X4>\extensions\x4_ai_influence"`).
   - Скрипт сначала проверяет все якоря. Если что-то не совпало — ничего не записывается, а несовпавший патч показывается в отчёте.
   - `--dry-run` — только проверка; `--rollback` — откат к прежнему состоянию из резервной копии.

Подробности — в [`Script for adding Russian localization/README.md`](Script%20for%20adding%20Russian%20localization/README.md) и `COMPATIBILITY.md`.

## Структура репозитория

| Путь | Назначение |
| --- | --- |
| `ui/`, `md/`, `aiscripts/`, `libraries/`, `t/`, `lua3p/`, `content.xml`, `ui.xml` | мод с уже внесённым переводом |
| `Script for adding Russian localization/` | установщик и файлы перевода для новых версий оригинального мода |
| `tools_ru/` | исходники перевода, сборка словаря, тесты (для игры не нужны) |

## Авторство и лицензия

- Оригинальный мод: **Moshine** — [github.com/KennyG1990/AiLive](https://github.com/KennyG1990/AiLive).
- Русский перевод: работа команды Nirosystem.
