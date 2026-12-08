@echo off
cd /d D:\Code\Cobi_Bread\cobi_control
set PATH=C:\Users\lenovo\tools\zig-x86_64-windows-0.17.0;%PATH%
zig build > C:\Users\lenovo\tools\app-build-log.txt 2>&1
echo BUILD_EXIT=%ERRORLEVEL% >> C:\Users\lenovo\tools\app-build-log.txt
