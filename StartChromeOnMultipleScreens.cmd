:: This batch file is provided to show digital signage content from playr.biz.
:: To read more on the purpose of this file and how to use it see the 
:: accompanying README.md file or contact your digital signage provider.
:: 
:: This script is targetting Windows 7 and later. 
:: It should work on Windows Vista,
:: Windows XP misses a number of commands  which means that this script 
:: should NOT be used it that version of Windows.
::
:: This file is licensed under the MIT license.
::
:: THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
:: EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES
:: OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
:: NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
:: HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
:: WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
:: FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
:: OTHER DEALINGS IN THE SOFTWARE.
@echo off
setlocal EnableExtensions EnableDelayedExpansion

:: tests\run_tests.cmd passes --call and a label, then returns before the player starts.
:: A normal start clears those switches and continues at :PLAYR_MAIN.
if /i not "%~1"=="--call" goto :PLAYR_MAIN
set "PLAYR_UNDER_TEST=1"
call %2 %3 %4 %5 %6 %7 %8 %9
set "PLAYR_RC=!errorlevel!"
call :WRITE_TEST_RESULT
exit /b !PLAYR_RC!

:PLAYR_MAIN
set "PLAYR_UNDER_TEST="
set "PLAYR_TEST_FORCE_BROWSER_STATE="

if not DEFINED IS_MINIMIZED (
  set "IS_MINIMIZED=1"
  start "" /min "%~dpnx0" %*
  exit
)

:: Prevent a second Task Scheduler / manual start from running another watchdog
:: alongside this one (that would launch browsers in a tight duplicate loop).
:: Creating the lock directory is atomic: only the first instance succeeds. After a hard kill the folder
:: can remain; delete it manually if a new start exits immediately:
::   rmdir "%TEMP%\playr_multiscreen_watchdog.lockdir"
set "playr_watchdog_lockdir=%TEMP%\playr_multiscreen_watchdog.lockdir"
call :ACQUIRE_WATCHDOG_LOCK
if errorlevel 1 (
  echo Playr multi-screen watchdog lock in use ^(%playr_watchdog_lockdir%^); exiting.
  echo If no Playr watchdog should be running, delete that folder and start again.
  exit /b 0
)
 

:: Log file for troubleshooting startup issues on signage players
::
set "playr_log=%TEMP%\playr_startup.log"
:: Rotate log when it grows beyond 1 MB
call :ROTATE_LOG_IF_NEEDED
echo.>> "%playr_log%"
call :LOG "===== StartChromeOnMultipleScreens ====="
call :LOG "Script: %~f0"
:: Locate playr_loader.html on the local Desktop or the OneDrive Desktop
:: %USERPROFILE% points to your personal profile directory, that usually can be found
:: at C:\Users\<your user name>
::
call :RESOLVE_LOADER_FILE
if errorlevel 1 (
  call :LOG "ERROR: playr_loader.html not found at:"
  call :LOG "  %playr_loader_desktop%"
  call :LOG "  %playr_loader_onedrive%"
  echo ERROR: playr_loader.html not found at:
  echo   %playr_loader_desktop%
  echo   %playr_loader_onedrive%
  call :WAIT_SECONDS 30
  exit /b 1
)
call :LOG "Loader: %playr_loader_file%"
:: use the url below if you want be able to set the channel to play on your dashboard.
:: Note: using this setting requires a one time registration of the playback device
:: using the dashboard (under Settings/Players)
::
set "channel1=http://play.playr.biz"
set "channel2=http://play.playr.biz"
set "channel3=http://play.playr.biz"

:: use three different user profiles to enable starting/running three instances
:: of the Chrome browser at the same time
set "user1=Screen1"
set "user2=Screen2"
set "user3=Screen3"

:: change and use the url below if you want to play a specific channel that cannot be
:: changed from your dashboard
:: Note: add /en, /nl or other language indication before /xxxx to enforce the
:: use of the correct locale
::
:: set channel1=http://playr.biz/xxxx/yyyy
:: set channel2=http://playr.biz/xxxx/zzzz
:: set channel3=http://playr.biz/xxxx/aaaa

:: Determine unique device ID
::
set "device_id="
set "defined=false"
for /f "tokens=3" %%a in ('REG QUERY HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Cryptography /v MachineGuid ^| findstr /ri "REG_SZ"') do set "device_id=%%a"
:: Plan B - hardware UUID via PowerShell (replaces deprecated wmic)
:: Done in a subroutine (not a nested for /f `"%powershell_exe%" ...`) to avoid the cmd /c
:: outer-quote-stripping bug that yields "syntax of the filename ... is incorrect".
call :ACCEPT_DEVICE_ID
if not defined device_id call :RESOLVE_DEVICE_ID_VIA_POWERSHELL
call :ACCEPT_DEVICE_ID
if "%defined%" == "true" goto DEVICE_ID_DEFINED

:: Plan C - MAC fallback (getmac CSV, locale-independent)
set "mac_address="
for /f "tokens=1 delims=," %%m in ('getmac /fo csv /nh 2^>nul') do (
  if not defined mac_address set "mac_address=%%~m"
)
set "mac_address=!mac_address:-=:!"
set "device_id=00020003-0004-0005-0006-000700080009;!mac_address:~0,17!"

:DEVICE_ID_DEFINED
call :LOG "Device ID: %device_id%"
:: Define the command line options for starting browser
:: set gpu_options="--ignore-gpu-blocklist --enable-experimental-canvas-features --enable-gpu-rasterization --enable-threaded-gpu-rasterization"
set "gpu_options="
set "persistency_options="
:: --disable-session-crashed-bubble has been deprecated since v57 at the latest
set "no_nagging_options=--disable-features=SameSiteByDefaultCookies,CookiesWithoutSameSiteMustBeSecure --disable-translate --no-first-run --disable-first-run-ui --no-default-browser-check --autoplay-policy=no-user-gesture-required --no-user-gesture-required --disable-search-engine-choice-screen --hide-crash-restore-bubble"

:: Dedicated Playr browser profile - avoids touching the user's normal Chrome/Edge profile.
:: Preventing the "didn't shut down correctly" warning without deleting Preferences, if patching that file is possible.
::
set "playr_profile_dir=%LOCALAPPDATA%\PlayrBrowserProfile"
if not exist "%playr_profile_dir%" mkdir "%playr_profile_dir%"

call :RESOLVE_BROWSER_EXECUTABLE

if not defined browser_executable (
  call :LOG "ERROR: No supported browser found"
  echo ERROR: No supported browser found
  call :WAIT_SECONDS 30
  exit /b 1
)

:: Pre-flight: browser executable must exist (!var! avoids ")" in "(x86)" breaking IF blocks)
if not exist "!browser_executable!" (
  where "!browser_executable!" >nul 2>nul
  if errorlevel 1 (
    call :LOG "ERROR: Browser not found: !browser_executable!"
    echo ERROR: Browser not found: !browser_executable!
    call :WAIT_SECONDS 30
    exit /b 1
  )
)
echo !browser_executable! | findstr /i /c:"iexplore.exe" >nul && call :LOG "WARNING: Using Internet Explorer fallback; kiosk flags may not work"
call :LOG "Browser: %browser_executable%"
call :LOG "Profile: %playr_profile_dir% (%user1%, %user2%, %user3%)"
call :LOG "Channels: %channel1% | %channel2% | %channel3%"
:: The window positions specified below will work when you use three 1080p screens (1920x1080)
:: If you use screens with a different resolution you may need to change the values below.
::
set "screen_position1=50,20"
set "screen_position2=2000,20"
set "screen_position3=4000,20"

call :BUILD_MULTI_APP_URLS
call :LOG "URL1: !app_url1!"
call :LOG "URL2: !app_url2!"
call :LOG "URL3: !app_url3!"
for %%E in ("%browser_executable%") do set "browser_process_name=%%~nxE"
call :LOG "Browser process: %browser_process_name% (expect 3 instances)"
:: set mouse pointer to left bottom corner in case css 'mouse: none' does not work
::
rundll32 user32.dll,SetCursorPos

:: Launch the (three) full screen browser
::
call :LAUNCH_PLAYR_BROWSERS

:: Watchdog: remote reboot command (curl) and local browser restart loop
::
set "watchdog_remote_poll_interval_in_sec=305"
set "watchdog_browser_check_interval_in_sec=30"
set "watchdog_response_file=%TEMP%\playr_watchdog_response.txt"
set "watchdog_http_status_file=%TEMP%\playr_watchdog_http_status.txt"
set "reboot_command=1"
call :ENCODE_DEVICE_ID_FOR_URL
:: Use delayed expansion (!var!) here: device_id_encoded may contain literal % sequences
:: (e.g. %3A) from URL-encoding. Percent expansion (%var%) would mis-pair those % signs
:: with %playr_log% on the same line and corrupt the command (breaks on non-English Windows).
set "watchdog_url=https://ajax.playr.biz/watchdogs/!device_id_encoded!/command"
call :LOG "Watchdog device id (encoded): !device_id_encoded!"
set "watchdog_remote_enabled=1"
where curl >nul 2>nul
if errorlevel 1 (
  set "watchdog_remote_enabled=0"
  call :LOG "WARNING: curl not found; remote reboot watchdog disabled"
  echo WARNING: curl not found. Remote reboot disabled; browser restart loop active. See %playr_log%
) else (
  call :LOG "Watchdog: remote poll every %watchdog_remote_poll_interval_in_sec%s"
)
call :LOG "Watchdog: browser check every %watchdog_browser_check_interval_in_sec%s"
:: first wait for the player to start properly
call :WAIT_SECONDS %watchdog_browser_check_interval_in_sec%

if "%watchdog_remote_enabled%"=="0" goto BROWSER_WATCHDOG_LOOP

:WATCHDOG_LOOP
:: default when the server does not respond or curl fails
set "response=2"
set "watchdog_http_status=000"
if exist "%watchdog_response_file%" del "%watchdog_response_file%" /Q >nul 2>nul
if exist "%watchdog_http_status_file%" del "%watchdog_http_status_file%" /Q >nul 2>nul
:: -L follows redirects so a 301/302 "Redirect..." body is not mistaken for a command.
:: -o writes the final body; -w writes only the final HTTP status to stdout (captured below).
curl -k -L -s -o "%watchdog_response_file%" -w "%%{http_code}" "!watchdog_url!" > "%watchdog_http_status_file%" 2>nul
set "curl_errorlevel=!errorlevel!"
if not "!curl_errorlevel!"=="0" (
  call :LOG "Watchdog - ERROR: curl failed, errorlevel !curl_errorlevel!"
) else (
  if exist "%watchdog_http_status_file%" (
    for /f "usebackq delims=" %%s in ("%watchdog_http_status_file%") do set "watchdog_http_status=%%s"
  )
  call :LOG "Watchdog - HTTP status: !watchdog_http_status!"
  if exist "%watchdog_response_file%" (
    call :LOG "Watchdog - raw body:"
    type "%watchdog_response_file%" >> "%playr_log%"
    echo.>> "%playr_log%"
    for /f "usebackq delims=" %%d in ("%watchdog_response_file%") do set "response=%%d"
  ) else (
    call :LOG "Watchdog - WARNING: curl returned no response file"
  )
)
call :SANITIZE_WATCHDOG_RESPONSE
if "%reboot_command%"=="%watchdog_response%" (
  call :LOG "Reboot command received from server"
  :: Clear the single-instance lock so the logon auto-start after reboot can create a new one.
  if defined playr_watchdog_lockdir if exist "%playr_watchdog_lockdir%" (
    rmdir "%playr_watchdog_lockdir%" 2>nul
    call :LOG "Removed watchdog lock before reboot: %playr_watchdog_lockdir%"
  )
  echo Rebooting the device in 30 seconds...
  shutdown /r /t 30
  exit /b 0
) else (
  call :LOG "Watchdog - processed server response: !watchdog_response! (from '!response!'), no reboot required"
)
call :RESTART_BROWSERS_IF_NEEDED
call :REASSERT_PLAYR_BROWSER_TOPMOST
call :LOG "Continuing watchdog (last server response: !watchdog_response!, HTTP !watchdog_http_status!)"
:: Sleep until the next remote poll, but re-check the browsers and re-assert the full-screen
:: windows every browser-check interval so a Windows 11 taskbar pop-up is corrected within
:: seconds instead of only once per (much longer) remote poll interval.
set /a "watchdog_remaining=watchdog_remote_poll_interval_in_sec"
:WATCHDOG_REMOTE_WAIT
if not defined watchdog_remaining set "watchdog_remaining=0"
if !watchdog_remaining! leq 0 goto WATCHDOG_LOOP
if !watchdog_remaining! lss !watchdog_browser_check_interval_in_sec! (
  call :WAIT_SECONDS !watchdog_remaining!
  set "watchdog_remaining=0"
) else (
  call :WAIT_SECONDS !watchdog_browser_check_interval_in_sec!
  set /a "watchdog_remaining-=watchdog_browser_check_interval_in_sec"
)
call :RESTART_BROWSERS_IF_NEEDED
call :REASSERT_PLAYR_BROWSER_TOPMOST
goto WATCHDOG_REMOTE_WAIT

:BROWSER_WATCHDOG_LOOP
call :RESTART_BROWSERS_IF_NEEDED
call :REASSERT_PLAYR_BROWSER_TOPMOST
call :WAIT_SECONDS %watchdog_browser_check_interval_in_sec%
goto BROWSER_WATCHDOG_LOOP

goto :eof

:LOG
:: Append a timestamped line to %playr_log%.
:: Usage: call :LOG "WARNING: curl returned no response file"
:: The message is copied from %~1 on its own quoted line, so literal % characters
:: in values such as URL-encoded device ids are not re-paired against %playr_log%.
:: It is then written with delayed expansion. An "&" in the message, such as
:: &watchdog_id= in the player URL, is therefore not a command separator.
set "playr_log_msg=%~1"
>>"%playr_log%" echo %date% %time% !playr_log_msg!
exit /b 0

:WAIT_SECONDS
:: Sleep %~1 seconds without relying on console stdin.
:: Do NOT use timeout.exe here: under start /min and Task Scheduler it often fails
:: immediately ("Input redirection is not supported"), which spins the watchdog and
:: respawns browsers about once per second. ping -n is reliable in those contexts.
:: "Missing operand" is avoided by validating that the argument is a positive integer
:: before any set /a or numeric IF.
call :COMPUTE_PING_COUNT %~1
ping -n !playr_ping_count! 127.0.0.1 >nul 2>nul
exit /b 0

:COMPUTE_PING_COUNT
set "playr_wait_secs=%~1"
if not defined playr_wait_secs set "playr_wait_secs=1"
echo !playr_wait_secs!| findstr /r "^[1-9][0-9]*$" >nul
if errorlevel 1 set "playr_wait_secs=1"
set /a "playr_ping_count=playr_wait_secs+1"
if !playr_ping_count! LSS 2 set "playr_ping_count=2"
exit /b 0

:RESOLVE_POWERSHELL_EXE
set "powershell_exe="
if exist "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" (
  set "powershell_exe=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
)
if not defined powershell_exe if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" (
  set "powershell_exe=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
)
if not defined powershell_exe (
  for /f "delims=" %%P in ('where powershell 2^>nul') do (
    if not defined powershell_exe set "powershell_exe=%%P"
  )
)
exit /b 0

:RESOLVE_WMIC_EXE
set "wmic_exe="
if exist "%SystemRoot%\System32\wbem\WMIC.exe" set "wmic_exe=%SystemRoot%\System32\wbem\WMIC.exe"
if not defined wmic_exe (
  for /f "delims=" %%W in ('where wmic 2^>nul') do (
    if not defined wmic_exe set "wmic_exe=%%W"
  )
)
exit /b 0

:RESOLVE_DEVICE_ID_VIA_POWERSHELL
call :RESOLVE_POWERSHELL_EXE
if not defined powershell_exe exit /b 0
"%powershell_exe%" -NoProfile -Command "(Get-WmiObject Win32_ComputerSystemProduct).UUID" > "%TEMP%\playr_device_id.txt" 2>nul
if exist "%TEMP%\playr_device_id.txt" (
  for /f "usebackq delims=" %%u in ("%TEMP%\playr_device_id.txt") do set "device_id=%%u"
  del "%TEMP%\playr_device_id.txt" /Q >nul 2>nul
)
set "device_id=!device_id: =!"
exit /b 0

:ENCODE_DEVICE_ID_FOR_URL
set "device_id_encoded=%device_id%"
set "DEVICE_ID=%device_id%"
call :RESOLVE_POWERSHELL_EXE
:: Do NOT run PowerShell inside for /f `"%powershell_exe%" ...`: with more than two
:: quote chars on the line, cmd /c strips the outer quotes and the exe path ends up with
:: a trailing quote -> "The filename, directory name, or volume label syntax is incorrect".
:: Instead redirect PowerShell stdout to a temp file (CMD does the redirect = ANSI text)
:: and read it back.
set "playr_encode_tmp=%TEMP%\playr_device_id_encoded.txt"
if defined PLAYR_UNDER_TEST set "playr_encode_tmp=%TEMP%\playr_device_id_encoded.under_test.txt"
if defined powershell_exe (
  "%powershell_exe%" -NoProfile -Command "[uri]::EscapeDataString($env:DEVICE_ID)" > "!playr_encode_tmp!" 2>nul
  if exist "!playr_encode_tmp!" (
    for /f "usebackq delims=" %%U in ("!playr_encode_tmp!") do set "device_id_encoded=%%U"
    del "!playr_encode_tmp!" /Q >nul 2>nul
    exit /b 0
  )
)
:: Fallback when PowerShell is unavailable: encode characters that break URL paths
call :ENCODE_DEVICE_ID_FALLBACK
exit /b 0

:LAUNCH_PLAYR_BROWSERS
call :PREPARE_PLAYR_PROFILE
call :LOG "Launching multi-screen browsers"
start "" "%browser_executable%" --user-data-dir="%playr_profile_dir%" --profile-directory=%user1% --chrome-frame %gpu_options% %persistency_options% %no_nagging_options% --window-position=%screen_position1% --start-fullscreen --kiosk --app="!app_url1!"
start "" "%browser_executable%" --user-data-dir="%playr_profile_dir%" --profile-directory=%user2% --chrome-frame %gpu_options% %persistency_options% %no_nagging_options% --window-position=%screen_position2% --start-fullscreen --kiosk --app="!app_url2!"
start "" "%browser_executable%" --user-data-dir="%playr_profile_dir%" --profile-directory=%user3% --chrome-frame %gpu_options% %persistency_options% %no_nagging_options% --window-position=%screen_position3% --start-fullscreen --kiosk --app="!app_url3!"
call :LOG "Browser launch requested for all screens"
:: Give Chrome time to create its process tree before the next "is it running?" check.
:: Without this settle delay the watchdog can relaunch while startup is still in progress.
call :WAIT_SECONDS 5
exit /b 0

:PREPARE_PLAYR_PROFILE
:: Never touch the profile of running browsers: deleting Singleton* locks or rewriting
:: Preferences under live Chrome/Edge instances disrupts them (and can look like a random
:: shutdown). Only clean locks / patch Preferences when NO Playr browser is using the
:: shared user-data-dir. Chrome does not create one OS process per --profile-directory;
:: three screens under one --user-data-dir often share a single browser process.
call :IS_PLAYR_BROWSER_RUNNING
if "!playr_browser_running!"=="1" (
  call :LOG "Playr browser profile already in use; skipping profile lock cleanup / Preferences patch"
  exit /b 0
)
call :LOG "Preparing Playr profile before launch"
:: Quote the path (%%~F strips quotes): %playr_profile_dir% lives under %LOCALAPPDATA%,
:: which contains the account name and may include spaces or other special characters.
for %%F in (
  "%playr_profile_dir%\SingletonLock"
  "%playr_profile_dir%\SingletonCookie"
  "%playr_profile_dir%\SingletonSocket"
) do (
  if exist "%%~F" del "%%~F" /Q >nul 2>nul
)
call :PATCH_PLAYR_PROFILE_PREFERENCES "%user1%"
call :PATCH_PLAYR_PROFILE_PREFERENCES "%user2%"
call :PATCH_PLAYR_PROFILE_PREFERENCES "%user3%"
exit /b 0

:PATCH_PLAYR_PROFILE_PREFERENCES
set "PLAYR_PROFILE=%playr_profile_dir%"
set "PLAYR_PROFILE_SUBDIR=%~1"
call :RESOLVE_POWERSHELL_EXE
if defined powershell_exe (
  call :LOG "Patching %PLAYR_PROFILE_SUBDIR% Preferences via PowerShell"
  "%powershell_exe%" -NoProfile -ExecutionPolicy Bypass -Command "$profileDir=$env:PLAYR_PROFILE; $sub=$env:PLAYR_PROFILE_SUBDIR; $p=Join-Path $profileDir (Join-Path $sub 'Preferences'); if(Test-Path $p){ try { $j=Get-Content -Raw $p | ConvertFrom-Json; if($null -eq $j.profile){ $j | Add-Member -MemberType NoteProperty -Name profile -Value ([pscustomobject]@{}) }; if($j.profile.PSObject.Properties.Name -contains 'exit_type'){ $j.profile.exit_type='Normal' } else { $j.profile | Add-Member -MemberType NoteProperty -Name exit_type -Value 'Normal' }; if($j.profile.PSObject.Properties.Name -contains 'exited_cleanly'){ $j.profile.exited_cleanly=$true } else { $j.profile | Add-Member -MemberType NoteProperty -Name exited_cleanly -Value $true }; $j | ConvertTo-Json -Depth 100 | Set-Content -Encoding UTF8 $p } catch { Rename-Item $p ($p + '.bad.' + (Get-Date -Format 'yyyyMMddHHmmss')) -Force } }" >nul 2>nul
  if not errorlevel 1 exit /b 0
  call :LOG "WARNING: PowerShell Preferences patch failed for %PLAYR_PROFILE_SUBDIR%; trying cscript"
)
set "cscript_exe="
if exist "%SystemRoot%\System32\cscript.exe" set "cscript_exe=%SystemRoot%\System32\cscript.exe"
if not defined cscript_exe (
  for /f "delims=" %%C in ('where cscript 2^>nul') do (
    if not defined cscript_exe set "cscript_exe=%%C"
  )
)
if defined cscript_exe (
  call :LOG "Patching %PLAYR_PROFILE_SUBDIR% Preferences via cscript"
  call :WRITE_PLAYR_PATCH_PREFERENCES
  "%cscript_exe%" //nologo "%TEMP%\playr_patch_preferences.vbs" "%playr_profile_dir%" "%PLAYR_PROFILE_SUBDIR%" >nul 2>nul
  exit /b 0
)
call :LOG "WARNING: PowerShell and cscript unavailable; deleting %PLAYR_PROFILE_SUBDIR% Preferences"
if exist "%playr_profile_dir%\%PLAYR_PROFILE_SUBDIR%\Preferences" (
  del "%playr_profile_dir%\%PLAYR_PROFILE_SUBDIR%\Preferences" /Q >nul 2>nul
)
exit /b 0

:WRITE_PLAYR_PATCH_PREFERENCES
set "playr_patch_vbs=%TEMP%\playr_patch_preferences.vbs"
if exist "%playr_patch_vbs%" del "%playr_patch_vbs%" /Q >nul 2>nul
(
echo Option Explicit
echo Dim profileDir, profileSubdir, prefsPath, fso, ts, content, badName, q
echo profileDir = WScript.Arguments^(0^)
echo If WScript.Arguments.Count ^>= 2 Then
echo   profileSubdir = WScript.Arguments^(1^)
echo   prefsPath = profileDir ^& "\" ^& profileSubdir ^& "\Preferences"
echo Else
echo   prefsPath = profileDir ^& "\Default\Preferences"
echo End If
echo Set fso = CreateObject^("Scripting.FileSystemObject"^)
echo If Not fso.FileExists^(prefsPath^) Then WScript.Quit 0
echo On Error Resume Next
echo Set ts = fso.OpenTextFile^(prefsPath, 1, False^)
echo content = ts.ReadAll
echo ts.Close
echo If Err.Number ^<^> 0 Then
echo   badName = prefsPath ^& ".bad." ^& Replace^(Replace^(Replace^(CStr^(Now^), ":", ""^), "/", ""^), " ", ""^)
echo   fso.MoveFile prefsPath, badName
echo   WScript.Quit 1
echo End If
echo q = Chr^(34^)
echo content = Replace^(content, q ^& "exited_cleanly" ^& q ^& ":false", q ^& "exited_cleanly" ^& q ^& ":true"^)
echo content = Replace^(content, q ^& "exited_cleanly" ^& q ^& ": false", q ^& "exited_cleanly" ^& q ^& ": true"^)
echo content = Replace^(content, q ^& "exit_type" ^& q ^& ":" ^& q ^& "Crashed" ^& q, q ^& "exit_type" ^& q ^& ":" ^& q ^& "Normal" ^& q^)
echo content = Replace^(content, q ^& "exit_type" ^& q ^& ": " ^& q ^& "Crashed" ^& q, q ^& "exit_type" ^& q ^& ": " ^& q ^& "Normal" ^& q^)
echo content = Replace^(content, q ^& "exit_type" ^& q ^& ":" ^& q ^& "Abnormal" ^& q, q ^& "exit_type" ^& q ^& ":" ^& q ^& "Normal" ^& q^)
echo content = Replace^(content, q ^& "exit_type" ^& q ^& ": " ^& q ^& "Abnormal" ^& q, q ^& "exit_type" ^& q ^& ": " ^& q ^& "Normal" ^& q^)
echo Set ts = fso.OpenTextFile^(prefsPath, 2, False^)
echo ts.Write content
echo ts.Close
echo If Err.Number ^<^> 0 Then
echo   badName = prefsPath ^& ".bad." ^& Replace^(Replace^(Replace^(CStr^(Now^), ":", ""^), "/", ""^), " ", ""^)
echo   fso.MoveFile prefsPath, badName
echo   WScript.Quit 1
echo End If
echo WScript.Quit 0
) > "%playr_patch_vbs%"
exit /b 0

:RESTART_BROWSERS_IF_NEEDED
:: Chrome with one --user-data-dir and three --profile-directory windows typically
:: keeps a SINGLE browser process (plus helpers), not three. Requiring count>=3 made
:: the watchdog believe screens were missing forever and relaunch every cycle.
call :IS_PLAYR_BROWSER_RUNNING
if "!playr_browser_running!"=="1" exit /b 0
call :LOG "WARNING: Playr browser (profile %playr_profile_dir%) not running; restarting all screens"
call :LAUNCH_PLAYR_BROWSERS
exit /b 0

:REASSERT_PLAYR_BROWSER_TOPMOST
:: Windows 11's rewritten taskbar intermittently draws itself on top of full-screen
:: (kiosk / --app) windows even though the browsers never actually left full screen.
:: Re-set every Playr browser window to TOPMOST (the same z-order band the taskbar uses,
:: re-inserting us above it) with SWP_NOMOVE^|SWP_NOSIZE^|SWP_NOACTIVATE (0x13) so we do
:: not move, resize or steal focus. Matching on the dedicated profile dir leaves any
:: unrelated browser windows alone. This is a backstop; the durable fix is a shell-less
:: kiosk (Shell Launcher). No-op when PowerShell is unavailable.
call :RESOLVE_POWERSHELL_EXE
if not defined powershell_exe exit /b 0
set "PLAYR_PROFILE_DIR=%playr_profile_dir%"
set "BROWSER_PROCESS=%browser_process_name%"
"%powershell_exe%" -NoProfile -Command "$ErrorActionPreference='SilentlyContinue'; $q=[char]34; $sig='[DllImport('+$q+'user32.dll'+$q+')] public static extern bool SetWindowPos(IntPtr h,IntPtr a,int x,int y,int cx,int cy,uint f);'; $t=Add-Type -MemberDefinition $sig -Name PlayrWinMS -Namespace Playr -PassThru; $p=$env:PLAYR_PROFILE_DIR; $n=$env:BROWSER_PROCESS; Get-CimInstance Win32_Process -Filter ('Name='''+$n+'''') -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -and $_.CommandLine.IndexOf($p,[StringComparison]::OrdinalIgnoreCase) -ge 0 } | ForEach-Object { $pr=Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue; if($pr -and $pr.MainWindowHandle -ne 0){ [Playr.PlayrWinMS]::SetWindowPos($pr.MainWindowHandle,([IntPtr]-1),0,0,0,0,0x13) | Out-Null } }" >nul 2>nul
exit /b 0

:IS_PLAYR_BROWSER_RUNNING
:: Sets playr_browser_running=1 when our shared Playr user-data-dir is in use.
set "playr_browser_running=0"
if defined PLAYR_UNDER_TEST if defined PLAYR_TEST_FORCE_BROWSER_STATE (
  set "playr_browser_running=!PLAYR_TEST_FORCE_BROWSER_STATE!"
  exit /b 0
)
set "PLAYR_PROFILE_DIR=%playr_profile_dir%"
set "BROWSER_PROCESS=%browser_process_name%"
call :RESOLVE_POWERSHELL_EXE
if defined powershell_exe (
  "%powershell_exe%" -NoProfile -Command "$p=$env:PLAYR_PROFILE_DIR; $n=$env:BROWSER_PROCESS; $f=$false; Get-CimInstance Win32_Process -Filter ('Name='''+$n+'''') -ErrorAction SilentlyContinue | ForEach-Object { if($_.CommandLine -and $_.CommandLine.IndexOf($p,[StringComparison]::OrdinalIgnoreCase) -ge 0){ $f=$true } }; if($f){exit 0}else{exit 1}" >nul 2>nul
  set "playr_ps_detect_errorlevel=!errorlevel!"
  if "!playr_ps_detect_errorlevel!"=="0" (
    set "playr_browser_running=1"
    exit /b 0
  )
)
call :RESOLVE_WMIC_EXE
if defined wmic_exe (
  "%wmic_exe%" process where "name='%browser_process_name%'" get CommandLine 2>nul | findstr /I /C:"%playr_profile_dir%" >nul
  if not errorlevel 1 (
    set "playr_browser_running=1"
    exit /b 0
  )
)
:: Last resort when CommandLine is inaccessible: any process with our image name.
:: On a dedicated signage PC this stops endless respawns; count is NOT required to be 3.
tasklist /FI "IMAGENAME eq %browser_process_name%" 2>nul | find /I "%browser_process_name%" >nul
if not errorlevel 1 set "playr_browser_running=1"
exit /b 0


:WRITE_TEST_RESULT
:: Dump subroutine outputs when tests\run_tests.cmd sets PLAYR_TEST_RESULT.
if not defined PLAYR_TEST_RESULT exit /b 0
>>"%PLAYR_TEST_RESULT%" echo device_id=!device_id!
>>"%PLAYR_TEST_RESULT%" echo defined=!defined!
>>"%PLAYR_TEST_RESULT%" echo device_id_encoded=!device_id_encoded!
>>"%PLAYR_TEST_RESULT%" echo watchdog_response=!watchdog_response!
>>"%PLAYR_TEST_RESULT%" echo response=!response!
>>"%PLAYR_TEST_RESULT%" echo browser_executable=!browser_executable!
>>"%PLAYR_TEST_RESULT%" echo playr_loader_file=!playr_loader_file!
>>"%PLAYR_TEST_RESULT%" echo playr_ping_count=!playr_ping_count!
>>"%PLAYR_TEST_RESULT%" echo playr_wait_secs=!playr_wait_secs!
>>"%PLAYR_TEST_RESULT%" echo playr_browser_running=!playr_browser_running!
>>"%PLAYR_TEST_RESULT%" echo app_url=!app_url!
>>"%PLAYR_TEST_RESULT%" echo app_url1=!app_url1!
>>"%PLAYR_TEST_RESULT%" echo app_url2=!app_url2!
>>"%PLAYR_TEST_RESULT%" echo app_url3=!app_url3!
>>"%PLAYR_TEST_RESULT%" echo playr_loader_file_normalized=!playr_loader_file_normalized!
exit /b 0

:ACQUIRE_WATCHDOG_LOCK
:: errorlevel 1 when another watchdog already owns the lock directory.
mkdir "%playr_watchdog_lockdir%" 2>nul
if errorlevel 1 exit /b 1
exit /b 0

:RESOLVE_LOADER_FILE
set "playr_loader_file="
set "playr_loader_desktop=%USERPROFILE%\Desktop\playr_loader.html"
set "playr_loader_onedrive=%USERPROFILE%\OneDrive\Desktop\playr_loader.html"
if exist "%playr_loader_desktop%" (
  set "playr_loader_file=%playr_loader_desktop%"
  exit /b 0
)
if exist "%playr_loader_onedrive%" (
  set "playr_loader_file=%playr_loader_onedrive%"
  exit /b 0
)
exit /b 1

:ROTATE_LOG_IF_NEEDED
if exist "%playr_log%" (
  for %%F in ("%playr_log%") do if %%~zF geq 1048576 del "%playr_log%"
)
exit /b 0

:ACCEPT_DEVICE_ID
:: Normalize device_id and set defined=true only for a usable id.
if defined device_id set "device_id=%device_id: =%"
if not defined device_id (
  set "defined=false"
  exit /b 0
)
set "device_id=!device_id:~0,36!"
set "defined=true"
if "%device_id%" == "00000000-0000-0000-0000-000000000000" set "defined=false"
if /i "%device_id:~0,4%" == "wmic" set "defined=false"
if /i "%device_id%" == "UUID" set "defined=false"
if "%device_id%" == "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF" set "defined=false"
if "%device_id%" == "00020003-0004-0005-0006-000700080009" set "defined=false"
exit /b 0

:RESOLVE_BROWSER_EXECUTABLE
:: Find browser: Chrome -> Chromium -> Edge -> Internet Explorer (legacy fallback)
:: Expand Program Files (x86) once; use pf86 in paths and !browser_executable! inside ( ) blocks.
::
set "pf86=%ProgramFiles(x86)%"
set "browser_executable="

:: Prefer Chrome
if exist "%LOCALAPPDATA%\Google\Chrome\Application\chrome.exe" set "browser_executable=%LOCALAPPDATA%\Google\Chrome\Application\chrome.exe"
if not defined browser_executable if exist "%pf86%\Google\Chrome\Application\chrome.exe" set "browser_executable=%pf86%\Google\Chrome\Application\chrome.exe"
if not defined browser_executable if exist "%ProgramFiles%\Google\Chrome\Application\chrome.exe" set "browser_executable=%ProgramFiles%\Google\Chrome\Application\chrome.exe"

:: Then Chromium
if not defined browser_executable if exist "%LOCALAPPDATA%\Chromium\Application\chrome.exe" set "browser_executable=%LOCALAPPDATA%\Chromium\Application\chrome.exe"
if not defined browser_executable if exist "%pf86%\Chromium\chrome.exe" set "browser_executable=%pf86%\Chromium\chrome.exe"
if not defined browser_executable if exist "%ProgramFiles%\Chromium\chrome.exe" set "browser_executable=%ProgramFiles%\Chromium\chrome.exe"

:: Then Edge (Chromium-based on supported Windows versions)
if not defined browser_executable if exist "%ProgramFiles%\Microsoft\Edge\Application\msedge.exe" set "browser_executable=%ProgramFiles%\Microsoft\Edge\Application\msedge.exe"
if not defined browser_executable if exist "%pf86%\Microsoft\Edge\Application\msedge.exe" set "browser_executable=%pf86%\Microsoft\Edge\Application\msedge.exe"

:: Last resort: Internet Explorer (legacy Windows only)
if not defined browser_executable if exist "%pf86%\Internet Explorer\iexplore.exe" set "browser_executable=%pf86%\Internet Explorer\iexplore.exe"
if not defined browser_executable if exist "%ProgramFiles%\Internet Explorer\iexplore.exe" set "browser_executable=%ProgramFiles%\Internet Explorer\iexplore.exe"
exit /b 0

:BUILD_MULTI_APP_URLS
set "replace=%%20"
set "playr_loader_file_normalized=%playr_loader_file: =!replace!%"
set "app_url1=file:///%playr_loader_file_normalized%?channel=%channel1%"
set "app_url2=file:///%playr_loader_file_normalized%?channel=%channel2%"
set "app_url3=file:///%playr_loader_file_normalized%?channel=%channel3%"
exit /b 0

:SANITIZE_WATCHDOG_RESPONSE
:: remove html/json tag/structure non-word characters
set "response=%response:<=%"
set "response=%response:>=%"
set "response=%response:!=%"
set "response=%response:/=%"
set "response=%response:[=%"
set "response=%response:]=%"
set "response=%response:{=%"
set "response=%response:}=%"
if defined response (
  set "watchdog_response=%response:~0,1%"
) else (
  set "watchdog_response=2"
)
exit /b 0

:ENCODE_DEVICE_ID_FALLBACK
set "device_id_encoded=%device_id%"
set "device_id_encoded=!device_id_encoded:;=%%3B!"
set "device_id_encoded=!device_id_encoded::=%%3A!"
set "device_id_encoded=!device_id_encoded: =%%20!"
exit /b 0
