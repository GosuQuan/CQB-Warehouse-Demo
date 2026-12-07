@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist "engine\Godot_v4.7.2-stable_win64.exe" (
  echo [CQB] Godot not found: engine\Godot_v4.7.2-stable_win64.exe
  echo [CQB] Download the Godot 4.7.2 standard build from https://godotengine.org/download
  echo [CQB] and extract it into the "engine" folder next to this script.
  pause
  exit /b 1
)
start "CQB Warehouse Demo" "engine\Godot_v4.7.2-stable_win64.exe" --path game
