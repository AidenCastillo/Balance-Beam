@echo off
rem Double click to open the live view. Change COM3 if your board shows up on another port.
cd /d "%~dp0"
python beam_live.py COM3
pause
