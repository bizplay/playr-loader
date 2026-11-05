@echo off
setlocal EnableExtensions EnableDelayedExpansion
:: Windows-only unit tests for StartChromeForPlayr.cmd and
:: StartChromeOnMultipleScreens.cmd. Run from a command prompt:
::   tests\run_tests.cmd
:: The tests call one subroutine at a time. They do not start Chrome, sleep,
:: poll the network, or reboot.

where powershell >nul 2>nul
if errorlevel 1 (
  echo PowerShell is required for these tests.
  exit /b 1
)

for %%I in ("%~dp0..") do set "ROOT=%%~fI"
set "SINGLE=%ROOT%\StartChromeForPlayr.cmd"
set "MULTI=%ROOT%\StartChromeOnMultipleScreens.cmd"
set "PASS=0"
set "FAIL=0"
set "CASE=0"
set "WORK=%TEMP%\playr_cmd_tests"
if exist "%WORK%" rmdir /s /q "%WORK%"
mkdir "%WORK%"
if errorlevel 1 (
  echo Could not create %WORK%
  exit /b 1
)

set "had_single=0"
if exist "%TEMP%\playr_single_watchdog.lockdir" set "had_single=1"
set "had_multi=0"
if exist "%TEMP%\playr_multiscreen_watchdog.lockdir" set "had_multi=1"
set "REAL_USERPROFILE=%USERPROFILE%"
set "REAL_LOCALAPPDATA=%LOCALAPPDATA%"
set "REAL_PROGRAMFILES=%ProgramFiles%"
set "REAL_PROGRAMFILES_X86=%ProgramFiles(x86)%"

echo Playr launcher unit tests
call :run_suite "%SINGLE%" single
call :run_suite "%MULTI%" multi

echo.
echo !PASS! passed, !FAIL! failed.
if !FAIL! gtr 0 (
  echo Failed-test files were left in:
  echo   !WORK!
  exit /b 1
)
rmdir /s /q "%WORK%"
exit /b 0

:run_suite
set "SCRIPT=%~1"
set "KIND=%~2"
set "TAG=%~n1"
set "PLAYR_TEST_RESULT="
set "PLAYR_TEST_FORCE_BROWSER_STATE="
set "playr_log=%WORK%\%TAG%.log"
echo.
echo !TAG!
if not exist "%SCRIPT%" (
  set "assert_name=script file is present"
  set "assert_expected=%SCRIPT%"
  set "assert_actual=missing"
  call :ASSERT_EQ
  exit /b 0
)
call :test_static
call :test_device_id
call :test_sanitize
call :test_wait
call :test_log
call :test_lock
call :test_loader
call :test_browser
call :test_rotate
call :test_encode
call :test_prepare
if /i "%KIND%"=="single" call :test_single_only
if /i "%KIND%"=="multi" call :test_multi_only
call :assert_real_locks_unchanged
exit /b 0

:test_static
call :expect_line ":WATCHDOG_LOOP" "watchdog loop is still in the script"
call :expect_line ":PLAYR_MAIN" "normal start still enters the player"
call :expect_text "shutdown /r /t 30" "reboot command is still in the script"
call :expect_text "IS_MINIMIZED" "minimized relaunch is still in the script"
call :expect_text "--call" "test entry point is present"
if /i "%KIND%"=="single" (
  call :expect_line ":LAUNCH_PLAYR_BROWSER" "single-screen launch label is present"
) else (
  call :expect_line ":LAUNCH_PLAYR_BROWSERS" "multi-screen launch label is present"
)
exit /b 0

:test_device_id
set "device_id=12345678-1234-1234-1234-1234567890AB"
call :CHECK_DEVICE "normal guid" "true" "12345678-1234-1234-1234-1234567890AB"
set "device_id=12345678-1234-1234-1234-1234567890ABEXTRA"
call :CHECK_DEVICE "guid longer than 36 chars" "true" "12345678-1234-1234-1234-1234567890AB"
set "device_id=12345678-1234-1234-1234-1234567890AB "
call :CHECK_DEVICE "guid with a trailing space" "true" "12345678-1234-1234-1234-1234567890AB"
set "device_id=AB CD"
call :CHECK_DEVICE "embedded spaces" "true" "ABCD"
set "device_id=00000000-0000-0000-0000-000000000000"
call :CHECK_DEVICE "nil guid" "false" "00000000-0000-0000-0000-000000000000"
set "device_id=00000000-0000-0000-0000-000000000000EXTRA"
call :CHECK_DEVICE "nil guid with trailing junk" "false" "00000000-0000-0000-0000-000000000000"
set "device_id=FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF"
call :CHECK_DEVICE "all-F guid" "false" "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF"
set "device_id=00020003-0004-0005-0006-000700080009"
call :CHECK_DEVICE "placeholder guid" "false" "00020003-0004-0005-0006-000700080009"
set "device_id=UUID"
call :CHECK_DEVICE "UUID header" "false" "UUID"
set "device_id=uuid"
call :CHECK_DEVICE "lowercase uuid header" "false" "uuid"
set "device_id=wmic-output"
call :CHECK_DEVICE "wmic prefix" "false" "wmic-output"
set "device_id=WmIc-1"
call :CHECK_DEVICE "mixed-case wmic prefix" "false" "WmIc-1"
set "device_id="
call :CHECK_DEVICE "empty id" "false" ""
set "device_id=   "
call :CHECK_DEVICE "spaces only" "false" ""
exit /b 0

:test_sanitize
set "response=2"
call :INVOKE :SANITIZE_WATCHDOG_RESPONSE
call :CHECK_SANITIZE "plain no-reboot" "2" "2"
set "response=1"
call :INVOKE :SANITIZE_WATCHDOG_RESPONSE
call :CHECK_SANITIZE "plain reboot" "1" "1"
set "response=1more"
call :INVOKE :SANITIZE_WATCHDOG_RESPONSE
call :CHECK_SANITIZE "first character is the command" "1more" "1"
set "response=<1>"
call :INVOKE :SANITIZE_WATCHDOG_RESPONSE
call :CHECK_SANITIZE "angle brackets" "1" "1"
set "response=<>"
call :INVOKE :SANITIZE_WATCHDOG_RESPONSE
call :CHECK_SANITIZE "brackets with nothing inside" "" "2"
set "response={1}"
call :INVOKE :SANITIZE_WATCHDOG_RESPONSE
call :CHECK_SANITIZE "braces" "1" "1"
set "response=[2]"
call :INVOKE :SANITIZE_WATCHDOG_RESPONSE
call :CHECK_SANITIZE "square brackets" "2" "2"
set "response=/status"
call :INVOKE :SANITIZE_WATCHDOG_RESPONSE
call :CHECK_SANITIZE "slashes" "status" "s"
exit /b 0

:test_wait
call :INVOKE :COMPUTE_PING_COUNT 1
call :CHECK_WAIT "one second" "1" "2"
call :INVOKE :COMPUTE_PING_COUNT 5
call :CHECK_WAIT "five seconds" "5" "6"
call :INVOKE :COMPUTE_PING_COUNT 10
call :CHECK_WAIT "ten seconds" "10" "11"
call :INVOKE :COMPUTE_PING_COUNT 0
call :CHECK_WAIT "zero becomes one second" "1" "2"
call :INVOKE :COMPUTE_PING_COUNT 00
call :CHECK_WAIT "leading zero is rejected" "1" "2"
call :INVOKE :COMPUTE_PING_COUNT abc
call :CHECK_WAIT "text becomes one second" "1" "2"
call :INVOKE :COMPUTE_PING_COUNT
call :CHECK_WAIT "missing argument becomes one second" "1" "2"
exit /b 0

:test_log
set "playr_log=%WORK%\%TAG%-message.log"
if exist "%playr_log%" del /q "%playr_log%"
set "PLAYR_TEST_RESULT="
call "%SCRIPT%" --call :LOG "channel=http://play.playr.biz&watchdog_id=ABC%%3ADEF"
set "PLAYR_TEST_RESULT=%WORK%\result.txt"
set "assert_file=%playr_log%"
set "assert_needle=channel=http://play.playr.biz&watchdog_id=ABC%%3ADEF"
set "assert_name=log line keeps ampersand and percent encoding"
call :ASSERT_TEXT_PRESENT
exit /b 0

:test_lock
set "playr_watchdog_lockdir=%WORK%\%TAG%-lock"
if exist "%playr_watchdog_lockdir%" rmdir /s /q "%playr_watchdog_lockdir%"
set "PLAYR_TEST_RESULT="
call "%SCRIPT%" --call :ACQUIRE_WATCHDOG_LOCK
set "lock_rc=!errorlevel!"
set "assert_name=first watchdog lock succeeds"
set "assert_expected=0"
set "assert_actual=!lock_rc!"
call :ASSERT_EQ
call "%SCRIPT%" --call :ACQUIRE_WATCHDOG_LOCK
set "lock_rc=!errorlevel!"
set "assert_name=second watchdog lock is rejected"
set "assert_expected=1"
set "assert_actual=!lock_rc!"
call :ASSERT_EQ
set "assert_file=%playr_watchdog_lockdir%"
set "assert_name=rejected lock leaves the directory in place"
call :ASSERT_EXISTS
rmdir "%playr_watchdog_lockdir%"
set "PLAYR_TEST_RESULT=%WORK%\result.txt"
exit /b 0

:test_loader
set /a CASE+=1
set "USERPROFILE=%WORK%\user!CASE!"
mkdir "%USERPROFILE%\Desktop" >nul 2>nul
mkdir "%USERPROFILE%\OneDrive\Desktop" >nul 2>nul
echo desktop>"%USERPROFILE%\Desktop\playr_loader.html"
echo onedrive>"%USERPROFILE%\OneDrive\Desktop\playr_loader.html"
call :INVOKE :RESOLVE_LOADER_FILE
set "assert_name=desktop loader wins when both copies exist"
set "assert_expected=%USERPROFILE%\Desktop\playr_loader.html"
set "assert_actual=!out_playr_loader_file!"
call :ASSERT_EQ
set "assert_name=desktop loader is found"
set "assert_expected=0"
set "assert_actual=!INVOKE_RC!"
call :ASSERT_EQ

set /a CASE+=1
set "USERPROFILE=%WORK%\user!CASE!"
mkdir "%USERPROFILE%\OneDrive\Desktop" >nul 2>nul
echo onedrive>"%USERPROFILE%\OneDrive\Desktop\playr_loader.html"
call :INVOKE :RESOLVE_LOADER_FILE
set "assert_name=OneDrive loader is used when Desktop has none"
set "assert_expected=%USERPROFILE%\OneDrive\Desktop\playr_loader.html"
set "assert_actual=!out_playr_loader_file!"
call :ASSERT_EQ

set /a CASE+=1
set "USERPROFILE=%WORK%\user!CASE!"
mkdir "%USERPROFILE%\Desktop" >nul 2>nul
mkdir "%USERPROFILE%\OneDrive\Desktop" >nul 2>nul
call :INVOKE :RESOLVE_LOADER_FILE
set "assert_name=missing loader returns errorlevel 1"
set "assert_expected=1"
set "assert_actual=!INVOKE_RC!"
call :ASSERT_EQ
set "assert_name=missing loader does not invent a path"
set "assert_expected="
set "assert_actual=!out_playr_loader_file!"
call :ASSERT_EQ
set "USERPROFILE=%REAL_USERPROFILE%"
exit /b 0

:test_browser
call :MAKE_BROWSER_ROOTS
echo.>"%BROOT%\Pf\Microsoft\Edge\Application\msedge.exe"
call :INVOKE :RESOLVE_BROWSER_EXECUTABLE
call :CHECK_BROWSER "Edge is used when Chrome is absent" "%BROOT%\Pf\Microsoft\Edge\Application\msedge.exe"

call :MAKE_BROWSER_ROOTS
echo.>"%BROOT%\Local\Google\Chrome\Application\chrome.exe"
echo.>"%BROOT%\Pf\Microsoft\Edge\Application\msedge.exe"
call :INVOKE :RESOLVE_BROWSER_EXECUTABLE
call :CHECK_BROWSER "per-user Chrome beats Edge" "%BROOT%\Local\Google\Chrome\Application\chrome.exe"

call :MAKE_BROWSER_ROOTS
echo.>"%BROOT%\Pf86\Google\Chrome\Application\chrome.exe"
echo.>"%BROOT%\Pf\Microsoft\Edge\Application\msedge.exe"
call :INVOKE :RESOLVE_BROWSER_EXECUTABLE
call :CHECK_BROWSER "Program Files (x86) Chrome beats Edge" "%BROOT%\Pf86\Google\Chrome\Application\chrome.exe"

call :MAKE_BROWSER_ROOTS
echo.>"%BROOT%\Pf\Chromium\chrome.exe"
call :INVOKE :RESOLVE_BROWSER_EXECUTABLE
call :CHECK_BROWSER "Chromium is used when Chrome is absent" "%BROOT%\Pf\Chromium\chrome.exe"

call :MAKE_BROWSER_ROOTS
echo.>"%BROOT%\Pf86\Internet Explorer\iexplore.exe"
call :INVOKE :RESOLVE_BROWSER_EXECUTABLE
call :CHECK_BROWSER "Internet Explorer is the last resort" "%BROOT%\Pf86\Internet Explorer\iexplore.exe"

call :MAKE_BROWSER_ROOTS
call :INVOKE :RESOLVE_BROWSER_EXECUTABLE
call :CHECK_BROWSER "no browser leaves the executable empty" ""
set "LOCALAPPDATA=%REAL_LOCALAPPDATA%"
set "ProgramFiles=%REAL_PROGRAMFILES%"
set "ProgramFiles(x86)=%REAL_PROGRAMFILES_X86%"
exit /b 0

:test_rotate
echo kept>"%WORK%\%TAG%-small.log"
set "playr_log=%WORK%\%TAG%-small.log"
call :INVOKE :ROTATE_LOG_IF_NEEDED
set "assert_file=%playr_log%"
set "assert_name=keeps a small log"
call :ASSERT_EXISTS
call :make_bytes "%WORK%\%TAG%-exact.log" 1048576
if not errorlevel 1 (
  set "playr_log=%WORK%\%TAG%-exact.log"
  call :INVOKE :ROTATE_LOG_IF_NEEDED
  set "assert_file=%WORK%\%TAG%-exact.log"
  set "assert_name=deletes a log of exactly 1 MB"
  call :ASSERT_MISSING
)
call :make_bytes "%WORK%\%TAG%-under.log" 1048575
if not errorlevel 1 (
  set "playr_log=%WORK%\%TAG%-under.log"
  call :INVOKE :ROTATE_LOG_IF_NEEDED
  set "assert_file=%WORK%\%TAG%-under.log"
  set "assert_name=keeps a log one byte under 1 MB"
  call :ASSERT_EXISTS
)
exit /b 0

:test_encode
set "device_id=AB-CD;EF:GH IJ"
set "encoded_expected=AB-CD%%3BEF%%3AGH%%20IJ"
call :INVOKE :ENCODE_DEVICE_ID_FALLBACK
set "assert_name=fallback encoding of ; : and space"
set "assert_expected=!encoded_expected!"
set "assert_actual=!out_device_id_encoded!"
call :ASSERT_EQ
call :INVOKE :ENCODE_DEVICE_ID_FOR_URL
set "assert_name=PowerShell encoding of ; : and space"
set "assert_expected=!encoded_expected!"
set "assert_actual=!out_device_id_encoded!"
call :ASSERT_EQ
set "device_id=12345678-1234-1234-1234-1234567890AB"
call :INVOKE :ENCODE_DEVICE_ID_FOR_URL
set "assert_name=a plain guid is unchanged by url encoding"
set "assert_expected=!device_id!"
set "assert_actual=!out_device_id_encoded!"
call :ASSERT_EQ
exit /b 0

:test_prepare
set "playr_profile_dir=%WORK%\prep-%TAG%"
set "browser_process_name=chrome.exe"
set "user1=Screen1"
set "user2=Screen2"
set "user3=Screen3"
mkdir "%playr_profile_dir%" >nul 2>nul
echo lock>"%playr_profile_dir%\SingletonLock"
echo lock>"%playr_profile_dir%\SingletonCookie"
echo lock>"%playr_profile_dir%\SingletonSocket"
if /i "%KIND%"=="single" call :plant_prefs "%playr_profile_dir%\Default"
if /i "%KIND%"=="multi" call :plant_three
set "PLAYR_TEST_FORCE_BROWSER_STATE=1"
call :INVOKE :PREPARE_PLAYR_PROFILE
set "assert_name=running browser reports playr_browser_running=1"
set "assert_expected=1"
set "assert_actual=!out_playr_browser_running!"
call :ASSERT_EQ
set "assert_file=%playr_profile_dir%\SingletonLock"
set "assert_name=running browser keeps SingletonLock"
call :ASSERT_EXISTS
if /i "%KIND%"=="single" call :expect_prefs "%playr_profile_dir%\Default\Preferences" "Crashed" "Normal" "running profile stays crashed"
if /i "%KIND%"=="multi" call :expect_crashed_screens
set "PLAYR_TEST_FORCE_BROWSER_STATE=0"
call :INVOKE :PREPARE_PLAYR_PROFILE
set "assert_name=stopped browser reports playr_browser_running=0"
set "assert_expected=0"
set "assert_actual=!out_playr_browser_running!"
call :ASSERT_EQ
set "assert_file=%playr_profile_dir%\SingletonLock"
set "assert_name=stopped browser deletes SingletonLock"
call :ASSERT_MISSING
set "assert_file=%playr_profile_dir%\SingletonCookie"
set "assert_name=stopped browser deletes SingletonCookie"
call :ASSERT_MISSING
set "assert_file=%playr_profile_dir%\SingletonSocket"
set "assert_name=stopped browser deletes SingletonSocket"
call :ASSERT_MISSING
if /i "%KIND%"=="single" call :expect_prefs "%playr_profile_dir%\Default\Preferences" "Normal" "Crashed" "stopped profile is marked clean"
if /i "%KIND%"=="multi" call :expect_clean_screens
set "PLAYR_TEST_FORCE_BROWSER_STATE="
exit /b 0

:test_single_only
set "playr_loader_file=C:\Signage\My Files\playr_loader.html"
set "channel=http://play.playr.biz"
set "device_id=DEV-1"
call :INVOKE :BUILD_SINGLE_APP_URL
set "assert_name=player url encodes spaces and keeps the watchdog id"
set "assert_expected=file:///C:\Signage\My%%20Files\playr_loader.html?channel=http://play.playr.biz&watchdog_id=DEV-1"
set "assert_actual=!out_app_url!"
call :ASSERT_EQ

set "playr_profile_dir=%WORK%\bad-%TAG%"
mkdir "%playr_profile_dir%\Default" >nul 2>nul
echo not-json>"%playr_profile_dir%\Default\Preferences"
call :INVOKE :PATCH_PLAYR_PROFILE_PREFERENCES
set "assert_file=%playr_profile_dir%\Default\Preferences"
set "assert_name=corrupt preferences are moved aside"
call :ASSERT_MISSING
set "assert_file=%playr_profile_dir%\Default\Preferences.bad.*"
set "assert_name=corrupt preferences keep a .bad copy"
call :ASSERT_EXISTS
exit /b 0

:test_multi_only
set "playr_loader_file=C:\Signage\My Files\playr_loader.html"
set "channel1=http://play.playr.biz/one"
set "channel2=http://play.playr.biz/two"
set "channel3=http://play.playr.biz/three"
call :INVOKE :BUILD_MULTI_APP_URLS
set "assert_name=screen 1 url encodes spaces"
set "assert_expected=file:///C:\Signage\My%%20Files\playr_loader.html?channel=http://play.playr.biz/one"
set "assert_actual=!out_app_url1!"
call :ASSERT_EQ
set "assert_name=screen 2 url uses channel 2"
set "assert_expected=file:///C:\Signage\My%%20Files\playr_loader.html?channel=http://play.playr.biz/two"
set "assert_actual=!out_app_url2!"
call :ASSERT_EQ
set "assert_name=screen 3 url uses channel 3"
set "assert_expected=file:///C:\Signage\My%%20Files\playr_loader.html?channel=http://play.playr.biz/three"
set "assert_actual=!out_app_url3!"
call :ASSERT_EQ
set "assert_file=%PLAYR_TEST_RESULT%"
set "assert_needle=watchdog_id"
set "assert_name=multi-screen urls do not add a watchdog id"
call :ASSERT_TEXT_ABSENT

set "playr_profile_dir=%WORK%\bad-%TAG%"
call :plant_prefs "%playr_profile_dir%\Screen1"
mkdir "%playr_profile_dir%\Screen2" >nul 2>nul
echo not-json>"%playr_profile_dir%\Screen2\Preferences"
call :INVOKE :PATCH_PLAYR_PROFILE_PREFERENCES Screen2
set "assert_file=%playr_profile_dir%\Screen2\Preferences"
set "assert_name=corrupt Screen2 preferences are moved aside"
call :ASSERT_MISSING
set "assert_file=%playr_profile_dir%\Screen2\Preferences.bad.*"
set "assert_name=corrupt Screen2 preferences keep a .bad copy"
call :ASSERT_EXISTS
call :expect_prefs "%playr_profile_dir%\Screen1\Preferences" "Crashed" "Normal" "Screen1 is left alone when Screen2 is patched"
exit /b 0

:plant_three
call :plant_prefs "%playr_profile_dir%\Screen1"
call :plant_prefs "%playr_profile_dir%\Screen2"
call :plant_prefs "%playr_profile_dir%\Screen3"
exit /b 0

:plant_prefs
mkdir "%~1" >nul 2>nul
set "PLAYR_TEST_PREFS=%~1\Preferences"
powershell -NoProfile -Command "[IO.File]::WriteAllText($env:PLAYR_TEST_PREFS, '{""profile"":{""exit_type"":""Crashed"",""exited_cleanly"":false}}')"
set "prefs_rc=!errorlevel!"
if not "!prefs_rc!"=="0" (
  echo   FAIL !TAG! could not write preferences !PLAYR_TEST_PREFS!
  set /a "FAIL+=1"
)
exit /b 0

:expect_crashed_screens
call :expect_prefs "%playr_profile_dir%\Screen1\Preferences" "Crashed" "Normal" "running Screen1 stays crashed"
call :expect_prefs "%playr_profile_dir%\Screen2\Preferences" "Crashed" "Normal" "running Screen2 stays crashed"
call :expect_prefs "%playr_profile_dir%\Screen3\Preferences" "Crashed" "Normal" "running Screen3 stays crashed"
exit /b 0

:expect_clean_screens
call :expect_prefs "%playr_profile_dir%\Screen1\Preferences" "Normal" "Crashed" "stopped Screen1 is marked clean"
call :expect_prefs "%playr_profile_dir%\Screen2\Preferences" "Normal" "Crashed" "stopped Screen2 is marked clean"
call :expect_prefs "%playr_profile_dir%\Screen3\Preferences" "Normal" "Crashed" "stopped Screen3 is marked clean"
exit /b 0

:expect_prefs
set "assert_file=%~1"
set "assert_needle=%~2"
set "assert_name=%~4"
call :ASSERT_TEXT_PRESENT
set "assert_needle=%~3"
set "assert_name=%~4 has no %~3"
call :ASSERT_TEXT_ABSENT
exit /b 0

:CHECK_DEVICE
call :INVOKE :ACCEPT_DEVICE_ID
set "assert_name=%~1 is %~2"
set "assert_expected=%~2"
set "assert_actual=!out_defined!"
call :ASSERT_EQ
set "assert_name=%~1 keeps the expected text"
set "assert_expected=%~3"
set "assert_actual=!out_device_id!"
call :ASSERT_EQ
exit /b 0

:CHECK_SANITIZE
set "assert_name=%~1 keeps the body"
set "assert_expected=%~2"
set "assert_actual=!out_response!"
call :ASSERT_EQ
set "assert_name=%~1 command character"
set "assert_expected=%~3"
set "assert_actual=!out_watchdog_response!"
call :ASSERT_EQ
exit /b 0

:CHECK_WAIT
set "assert_name=%~1 wait"
set "assert_expected=%~2"
set "assert_actual=!out_playr_wait_secs!"
call :ASSERT_EQ
set "assert_name=%~1 ping count"
set "assert_expected=%~3"
set "assert_actual=!out_playr_ping_count!"
call :ASSERT_EQ
exit /b 0

:CHECK_BROWSER
set "assert_name=%~1"
set "assert_expected=%~2"
set "assert_actual=!out_browser_executable!"
call :ASSERT_EQ
exit /b 0

:MAKE_BROWSER_ROOTS
set /a CASE+=1
set "BROOT=%WORK%\browser!CASE!"
for %%D in (
  "%BROOT%\Local\Google\Chrome\Application"
  "%BROOT%\Local\Chromium\Application"
  "%BROOT%\Pf\Google\Chrome\Application"
  "%BROOT%\Pf\Chromium"
  "%BROOT%\Pf\Microsoft\Edge\Application"
  "%BROOT%\Pf\Internet Explorer"
  "%BROOT%\Pf86\Google\Chrome\Application"
  "%BROOT%\Pf86\Chromium"
  "%BROOT%\Pf86\Microsoft\Edge\Application"
  "%BROOT%\Pf86\Internet Explorer"
) do mkdir "%%~D" >nul 2>nul
set "LOCALAPPDATA=%BROOT%\Local"
set "ProgramFiles=%BROOT%\Pf"
set "ProgramFiles(x86)=%BROOT%\Pf86"
exit /b 0

:make_bytes
set "PLAYR_TEST_BIG=%~1"
set "PLAYR_TEST_BIG_N=%~2"
powershell -NoProfile -Command "$fs=[IO.File]::Create($env:PLAYR_TEST_BIG); $fs.SetLength([int64]$env:PLAYR_TEST_BIG_N); $fs.Close()"
if errorlevel 1 (
  echo   FAIL !TAG! could not create !PLAYR_TEST_BIG!
  set /a "FAIL+=1"
  exit /b 1
)
exit /b 0

:expect_line
findstr /X /C:"%~1" "%SCRIPT%" >nul
set "found_rc=!errorlevel!"
set "assert_name=%~2"
set "assert_expected=0"
set "assert_actual=!found_rc!"
call :ASSERT_EQ
exit /b 0

:expect_text
findstr /C:"%~1" "%SCRIPT%" >nul
set "found_rc=!errorlevel!"
set "assert_name=%~2"
set "assert_expected=0"
set "assert_actual=!found_rc!"
call :ASSERT_EQ
exit /b 0

:assert_real_locks_unchanged
set "now_single=0"
if exist "%TEMP%\playr_single_watchdog.lockdir" set "now_single=1"
set "now_multi=0"
if exist "%TEMP%\playr_multiscreen_watchdog.lockdir" set "now_multi=1"
set "assert_name=left the single-screen watchdog lock alone"
set "assert_expected=!had_single!"
set "assert_actual=!now_single!"
call :ASSERT_EQ
set "assert_name=left the multi-screen watchdog lock alone"
set "assert_expected=!had_multi!"
set "assert_actual=!now_multi!"
call :ASSERT_EQ
exit /b 0

:INVOKE
set "PLAYR_TEST_RESULT=%WORK%\result.txt"
if exist "%PLAYR_TEST_RESULT%" del /q "%PLAYR_TEST_RESULT%" >nul 2>nul
for %%K in (
  device_id
  defined
  device_id_encoded
  watchdog_response
  response
  browser_executable
  playr_loader_file
  playr_ping_count
  playr_wait_secs
  playr_browser_running
  app_url
  app_url1
  app_url2
  app_url3
  playr_loader_file_normalized
) do set "out_%%K="
if "%~2"=="" (
  call "%SCRIPT%" --call %~1
) else (
  call "%SCRIPT%" --call %~1 %2
)
set "INVOKE_RC=!errorlevel!"
if not exist "%PLAYR_TEST_RESULT%" (
  echo   FAIL !TAG! %~1 wrote no result file
  set /a "FAIL+=1"
  exit /b !INVOKE_RC!
)
for /f "usebackq eol=# tokens=1* delims==" %%A in ("%PLAYR_TEST_RESULT%") do (
  set "out_%%A=%%B"
)
exit /b !INVOKE_RC!

:ASSERT_EQ
if "!assert_expected!"=="!assert_actual!" (
  echo   PASS !TAG! !assert_name!
  set /a "PASS+=1"
  exit /b 0
)
echo   FAIL !TAG! !assert_name!
echo     expected: [!assert_expected!]
echo     actual:   [!assert_actual!]
set /a "FAIL+=1"
exit /b 0

:ASSERT_TEXT_PRESENT
findstr /L /C:"!assert_needle!" "!assert_file!" >nul
if errorlevel 1 (
  echo   FAIL !TAG! !assert_name!
  echo     not found in !assert_file!: [!assert_needle!]
  set /a "FAIL+=1"
) else (
  echo   PASS !TAG! !assert_name!
  set /a "PASS+=1"
)
exit /b 0

:ASSERT_TEXT_ABSENT
findstr /L /C:"!assert_needle!" "!assert_file!" >nul
if errorlevel 1 (
  echo   PASS !TAG! !assert_name!
  set /a "PASS+=1"
) else (
  echo   FAIL !TAG! !assert_name!
  echo     unexpectedly found in !assert_file!: [!assert_needle!]
  set /a "FAIL+=1"
)
exit /b 0

:ASSERT_EXISTS
if exist "!assert_file!" (
  echo   PASS !TAG! !assert_name!
  set /a "PASS+=1"
) else (
  echo   FAIL !TAG! !assert_name!
  echo     missing: [!assert_file!]
  set /a "FAIL+=1"
)
exit /b 0

:ASSERT_MISSING
if exist "!assert_file!" (
  echo   FAIL !TAG! !assert_name!
  echo     still present: [!assert_file!]
  set /a "FAIL+=1"
) else (
  echo   PASS !TAG! !assert_name!
  set /a "PASS+=1"
)
exit /b 0
