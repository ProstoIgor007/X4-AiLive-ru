# Russian localization of the AiLive mod

Russian localization of the AiLive mod (**AiLive 3.8.6 RC1 — Love Takes Time**, `x4_ai_influence`) for **X4: Foundations**.

The repository holds the complete mod with the Russian interface already applied, plus an installer script
that can apply the same translation to a fresh copy of the original mod.

The mod itself belongs to its author **Moshine** ([KennyG1990/AiLive](https://github.com/KennyG1990/AiLive)).
This repository contains only the Russian translation by the Nirosystem team: no gameplay logic is changed, the mod keeps working exactly as in the original — only the interface text is translated.

## What is translated

- The whole in-game UI: settings, hub, boards, orders, notifications, tooltips, search (the translation dictionary currently contains 7,308 entries).
- Corps board ("Orders of the day", "Corps log", "In Memoriam"), ranks, promotions and awards.
- Diplomacy, politics, war ledger, contracts, news, chat windows and dialogue sidebars.
- **Getting started / THE GUIDE**: the nine "Your first days" tasks, the guide pages, "In plain words" (the terms), and the new **WORDS-SCRIPTS** page that explains how to give orders in plain Russian words.
- **Your people** and companions: roles, traits, captions.
- **MOD GUIDE** button in THE WORLD: opens the GUIDE tab right on "THE GUIDE".
- The AI itself answers in Russian: `SETTINGS > OTHER > PROMPTS` holds the system prompt (reset button included).
- **Battle orders and doctrines in Russian**: the plan reader understands "Фаза 1: …", "Этап 1: …", "Замысел: …", "План Б: …", "если …, то …", "готово когда …"; doctrines take Russian branch names, geofences ("никогда не входить в сектор …") and overrides ("несмотря на доктрину").
- Installer fixes for the chat window (message backgrounds, Back button closing the whole conversation).

## What's new in this release (02)

- **Battle orders in Russian.** "Фаза 1: … Фаза 2: …", "Этап 1: …", "Замысел: …", "План Б: …", "если …, то …",
  "готово когда …" — the operation plan is built from Russian order text exactly as from English: the same phases,
  branches and end states.
- **Doctrines in Russian.** Branch names (боевая:, разведка:, снабжение:, …), geofences ("никогда не входить в
  сектор …", "держитесь подальше от …") and overrides ("несмотря на доктрину", "игнорируй доктрину") are read.
- **Russian words for the mod's word readers** (`aic_ru_words.lua`): market, persuasion, fleet orders, governor,
  stations, war, doctrine questions — the Russian phrases the mod acts on.
- **Fleet and officers screens**: FLEET > OPERATION, ORDER FLOW, the officers' dossier, doctrine and standing
  orders — the remaining English strings are translated.
- **An order the model writes as JSON**: if the AI puts the order JSON into the reply text instead of the `orders`
  field, it is no longer shown in the chat and the order still runs.
- **Chat and interaction menu**: the Back button closes the whole conversation; "Speak to AI" no longer hides
  vanilla actions and is offered to station managers in the free third slot; "Comm-link (AiLive)", "Hail …",
  "Battle Tracker (AiLive)" and their tooltips are translated.
- **GUIDE tab** fully translated: "Your first days" (9 tasks), the 15 guide pages and "In plain words"
  (WARNO, FRAGO, INTENT, MAIN EFFORT, RULES OF ENGAGEMENT).
- New 16th guide page **WORDS-SCRIPTS** — the main Russian word commands the mod understands (market, orders,
  governor, etc.).
- New **MOD GUIDE** button in THE WORLD, under "Getting started": opens the guide itself, not the last selected view.
- "Your people" and companions: roles, traits and captions are translated.
- Mod notifications are translated.
- The installer now copies 4 translation files and applies 62 patches (6 required + 56 optional).
- Dictionary: 7308 entries.

## Install

### Option A — ready-to-use mod folder

This folder already contains the complete mod with the Russian interface: the original AiLive is **not** required.

1. Install and launch **Nirosystem** (https://nirosystem.site/download). The mod can interact with Nirosystem.
2. Copy the `x4_ai_influence` folder into `<Steam>/steamapps/common/X4 Foundations/extensions/`.
   Keep the folder name exactly `x4_ai_influence` — it is the extension ID.
3. Start X4, make sure **Extensions** shows "x4 AiLive" enabled, load a game, open a comm with any NPC and choose **Speak to AI**.

### Option B — apply the translation to a fresh copy of the original mod (optional)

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

В репозитории лежит полный мод с уже внесённым русским интерфейсом и установщик, который накладывает
тот же перевод на свежую копию оригинального мода.

Сам мод принадлежит его автору **Moshine** ([KennyG1990/AiLive](https://github.com/KennyG1990/AiLive)).
В этом репозитории — только русский перевод от команды Nirosystem: логика игры не меняется, мод работает так же, как оригинал, переведён только текст интерфейса.

## Что переведено

- Весь интерфейс в игре: настройки, хаб, доски, приказы, уведомления, подсказки, поиск (словарь перевода сейчас содержит 7308 записей).
- «Корпус»: «Приказы дня», «Журнал корпуса», «Памятник», звания, повышения и награды.
- Дипломатия, власть, военный журнал, контракты, новости, окна чата и боковая информация в диалогах.
- **«Руководство»**: девять задач «Первые дни», страницы руководства, «Простыми словами» (термины) и новая страница **«СЛОВА-СКРИПТЫ»** — как отдавать приказы обычными русскими словами.
- **«Ваши люди»** и спутники: роли, черты, подписи.
- Кнопка **«РУКОВОДСТВО ПО МОДУ»** в разделе МИР: открывает вкладку «Руководство» сразу на самом руководстве.
- Нейросеть отвечает по-русски: промт лежит в `НАСТРОЙКИ > ПРОЧЕЕ > ПРОМТЫ` (там же кнопка сброса).
- **Боевые приказы и доктрины по-русски**: план операции читается из русского текста — «Фаза 1: …», «Этап 1: …», «Замысел: …», «План Б: …», «если …, то …», «готово когда …»; доктрины понимают русские ветки, геозоны («никогда не входить в сектор …») и оговорки («несмотря на доктрину»).
- Исправления установщика для окна чата (фон сообщений, кнопка «Назад» закрывает весь диалог).

## Что нового в версии 02

- **Боевые приказы по-русски.** «Фаза 1: … Фаза 2: …», «Этап 1: …», «Замысел: …», «План Б: …», «если …, то …»,
  «готово когда …» — план операции строится из русского текста приказа так же, как из английского: те же фазы,
  ветки и условия завершения.
- **Доктрины по-русски.** Ветки (боевая:, разведка:, снабжение:, …), геозоны («никогда не входить в сектор …»,
  «держитесь подальше от …») и оговорки («несмотря на доктрину», «игнорируй доктрину») читаются из русского текста.
- **Русские слова для словесных читателей мода** (`aic_ru_words.lua`): рынок, убеждение, приказы флоту, губернатор,
  станции, война, вопросы о доктрине — русские фразы, на которые мод реагирует.
- **Экраны флота и офицеров**: ОПЕРАЦИЯ, ПОТОК ПРИКАЗОВ, досье офицера, доктрина и «ПОСТОЯННЫЕ ПРИКАЗЫ» —
  оставшиеся английские строки переведены.
- **Приказ, написанный моделью как JSON**: если нейросеть положила JSON приказа в текст ответа вместо поля `orders`,
  он больше не показывается в чате, а приказ всё равно выполняется.
- **Чат и меню действий**: кнопка «Назад» закрывает весь диалог; «Поговорить с ИИ» больше не перекрывает стандартные
  действия и предлагается менеджерам станции в свободном третьем слоте; «Comm-link (AiLive)», «Hail …»,
  «Battle Tracker (AiLive)» и их подсказки переведены.
- Вкладка «Руководство» переведена полностью: «Первые дни» (9 задач), 15 страниц руководства и «Простыми словами»
  (WARNO, FRAGO, INTENT, MAIN EFFORT, RULES OF ENGAGEMENT).
- Новая 16-я страница руководства **«СЛОВА-СКРИПТЫ»** — основные русские слова-команды, которые понимает мод
  (рынок, приказы, губернатор и т. д.).
- Новая кнопка **«РУКОВОДСТВО ПО МОДУ»** в разделе МИР под «Начало работы»: открывает само руководство, а не
  последний выбранный подвид.
- «Ваши люди» и спутники: переведены роли, черты и подписи.
- Уведомления мода переведены.
- Установщик копирует 4 файла-носителя перевода и вносит 62 правки (6 обязательных + 56 необязательных).
- Словарь: 7308 записей.

## Установка

### Вариант А — готовая папка мода

В этом архиве уже лежит полный мод с русским интерфейсом: оригинальный AiLive **не** требуется.

1. Установите и запустите **Nirosystem** (https://nirosystem.site/download). Мод может взаимодействовать с Nirosystem.
2. Скопируйте папку `x4_ai_influence` в `<Steam>/steamapps/common/X4 Foundations/extensions/`.
   Имя папки должно быть ровно `x4_ai_influence` — это ID расширения.
3. Запустите X4, проверьте, что в «Расширениях» включён «x4 AiLive», загрузите игру, откройте связь с любым NPC и выберите **«Поговорить с ИИ»**.

### Вариант Б — наложить перевод на свежий оригинал мода (необязательно)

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
