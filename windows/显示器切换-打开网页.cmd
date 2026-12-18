@echo off
chcp 65001 >nul
cd /d "%~dp0"

where py >nul 2>nul
if %errorlevel%==0 (
    py -3 discover_monitor_switch.py --open --scan
    goto :done
)

where python >nul 2>nul
if %errorlevel%==0 (
    python discover_monitor_switch.py --open --scan
    goto :done
)

echo 未找到 Python，无法嗅探。请确认已安装 Python。
pause
exit /b 1

:done
if errorlevel 1 (
    echo.
    echo 未发现切换服务：请确认 Mac 上的切换服务已启动（双击 monitor-switch-mac/启动服务.command）。
    pause
)