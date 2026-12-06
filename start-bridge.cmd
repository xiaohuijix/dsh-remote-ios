@echo off
chcp 65001 >nul
setlocal

rem 优先用 DSH 自带的 Node，其次用系统 Node
set "NODE_EXE=%USERPROFILE%\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\node\bin\node.exe"
if not exist "%NODE_EXE%" set "NODE_EXE=node"

if "%~1"=="" (
  echo.
  echo 用法：start-bridge.cmd 你的口令
  echo 例：  start-bridge.cmd my-secret-code
  echo.
  pause
  exit /b 1
)

echo 正在启动 DSH Bridge...
"%NODE_EXE%" "%~dp0Tools\dsh-bridge.mjs" --code %*
pause
