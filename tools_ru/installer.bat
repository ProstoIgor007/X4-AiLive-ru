@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
where py >nul 2>nul
if %errorlevel%==0 (
    py -X utf8 "%~dp0apply_ru.py" %*
) else (
    python -X utf8 "%~dp0apply_ru.py" %*
)
set RC=%errorlevel%
if "%~1"=="" pause
exit /b %RC%
