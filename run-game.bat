@echo off
rem run-game：项目统一自检入口（见 AGENTS.md 第 4 节）
python "%~dp0tools\run_game.py" %*
exit /b %ERRORLEVEL%
