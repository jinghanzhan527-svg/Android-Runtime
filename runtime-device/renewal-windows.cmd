@echo off
setlocal DisableDelayedExpansion
py -3 -c "import sys; sys.exit(sys.version_info < (3,10))" >nul 2>&1
if not errorlevel 1 goto py
python -c "import sys; sys.exit(sys.version_info < (3,10))" >nul 2>&1
if not errorlevel 1 goto python
echo Python 3.10 or newer is required. No software was installed.
pause
exit /b 2
:py
py -3 "%~dp0renewal_assistant.py" menu
exit /b %ERRORLEVEL%
:python
python "%~dp0renewal_assistant.py" menu
exit /b %ERRORLEVEL%
