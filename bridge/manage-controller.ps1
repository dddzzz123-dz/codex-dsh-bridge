param(
  [ValidateSet('start', 'stop', 'restart', 'status')]
  [string]$Action = 'status'
)

$ErrorActionPreference = 'Stop'
$BridgeRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$Workspace = Split-Path -Parent $BridgeRoot
$Runtime = Join-Path $BridgeRoot 'runtime'
$PidFile = Join-Path $Runtime 'controller.pid'
$NodeCommand = Get-Command node -ErrorAction SilentlyContinue
if (-not $NodeCommand) { throw 'Node.js is required and node was not found on PATH.' }
$Node = $NodeCommand.Source
$Controller = Join-Path $BridgeRoot 'controller\controller.mjs'
$BridgeHost = if ($env:CODEX_BRIDGE_HOST) { $env:CODEX_BRIDGE_HOST } else { '127.0.0.1' }
$BridgePort = if ($env:CODEX_BRIDGE_PORT) { $env:CODEX_BRIDGE_PORT } else { '32123' }
$Health = "http://${BridgeHost}:${BridgePort}/health"

function Get-BridgeHealth {
  try {
    Invoke-RestMethod -Uri $Health -TimeoutSec 2
  } catch {
    $null
  }
}

function Start-Bridge {
  $health = Get-BridgeHealth
  if ($health) {
    Write-Output "already running: threadId=$($health.threadId)"
    return
  }

  New-Item -ItemType Directory -Force -Path $Runtime | Out-Null
  $process = Start-Process -FilePath $Node `
    -ArgumentList @($Controller) `
    -WorkingDirectory $(if ($env:CODEX_BRIDGE_WORKSPACE) { $env:CODEX_BRIDGE_WORKSPACE } else { $Workspace }) `
    -WindowStyle Hidden `
    -RedirectStandardOutput (Join-Path $Runtime 'controller.out.log') `
    -RedirectStandardError (Join-Path $Runtime 'controller.err.log') `
    -PassThru
  Set-Content -LiteralPath $PidFile -Value $process.Id -Encoding ascii

  for ($i = 0; $i -lt 240; $i++) {
    Start-Sleep -Milliseconds 500
    $health = Get-BridgeHealth
    if ($health) {
      Write-Output "started: pid=$($process.Id) threadId=$($health.threadId)"
      return
    }
  }
  throw "Controller did not become healthy. See $Runtime\controller.err.log"
}

function Stop-Bridge {
  if (-not (Test-Path -LiteralPath $PidFile)) {
    Write-Output 'no controller pid file'
    return
  }
  $processId = [int](Get-Content -LiteralPath $PidFile -Raw)
  $process = Get-CimInstance Win32_Process -Filter "ProcessId = $processId" -ErrorAction SilentlyContinue
  if ($process -and $process.CommandLine -like '*controller.mjs*') {
    Stop-Process -Id $processId
    Write-Output "stopped: pid=$processId"
  } else {
    Write-Output "pid $processId is not the bridge controller; left untouched"
  }
  Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
}

switch ($Action) {
  'start' { Start-Bridge }
  'stop' { Stop-Bridge }
  'restart' { Stop-Bridge; Start-Sleep -Seconds 1; Start-Bridge }
  'status' {
    $health = Get-BridgeHealth
    if ($health) { $health | ConvertTo-Json -Depth 5 } else { Write-Output 'stopped' }
  }
}
