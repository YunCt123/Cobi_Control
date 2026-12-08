@echo off
cd /d D:\Code\Cobi_Bread\cobi_control
git push -u origin master > C:\Users\lenovo\tools\push-log.txt 2>&1
echo PUSH_EXIT=%ERRORLEVEL% >> C:\Users\lenovo\tools\push-log.txt
