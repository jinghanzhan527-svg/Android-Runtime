@echo off
setlocal DisableDelayedExpansion
if "%~1"=="" goto help
if not exist "%~f1" goto missing
set "IPA=%~f1"
set "REPORT=%~dp1ipa-report.json"
py -3 -c "import sys; sys.exit(sys.version_info < (3,10))" >nul 2>&1
if not errorlevel 1 goto py
python -c "import sys; sys.exit(sys.version_info < (3,10))" >nul 2>&1
if not errorlevel 1 goto python
echo Python 3.10 or newer is required. No installation was attempted.
set "RC=2"
goto done
:py
if exist "%REPORT%" goto py_report
py -3 "%~dp0verify_device_ipa.py" "%IPA%"
goto result
:py_report
py -3 "%~dp0verify_device_ipa.py" "%IPA%" --report "%REPORT%"
goto result
:python
if exist "%REPORT%" goto python_report
python "%~dp0verify_device_ipa.py" "%IPA%"
goto result
:python_report
python "%~dp0verify_device_ipa.py" "%IPA%" --report "%REPORT%"
goto result
:result
set "RC=%ERRORLEVEL%"
goto done
:help
echo Drag the Android Runtime unsigned .ipa onto this file.
echo Put the matching trusted ipa-report.json alongside the IPA first.
set "RC=2"
goto done
:missing
echo The IPA file was not found.
set "RC=2"
:done
echo.
pause
exit /b %RC%
