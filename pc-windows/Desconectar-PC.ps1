# AntiGem PC Connector - cerrar la conexion local

$dir     = Split-Path -Parent $MyInvocation.MyCommand.Path
$pidFile = Join-Path $dir "tunel.pid"

Write-Host ""

if (-not (Test-Path $pidFile)) {
    Write-Host "  No habia una conexion local abierta." -ForegroundColor Yellow
    Read-Host "  Pulsa Enter para cerrar"
    exit 0
}

$valor = (Get-Content $pidFile -Raw).Trim()
if ($valor -match "^\d+$") {
    try {
        $proceso = Get-Process -Id ([int]$valor) -ErrorAction SilentlyContinue
        if ($proceso) {
            Stop-Process -Id ([int]$valor) -Force -ErrorAction SilentlyContinue
            Write-Host "  Conexion local cerrada." -ForegroundColor Green
        } else {
            Write-Host "  La conexion ya estaba cerrada." -ForegroundColor Gray
        }
    } catch {
        Write-Host "  No se pudo cerrar el proceso $valor." -ForegroundColor Red
    }
}

Remove-Item $pidFile -Force -ErrorAction SilentlyContinue

# Cierra tambien cualquier tunel que haya quedado sin archivo de PID.
try {
    $viejos = Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction Stop |
        Where-Object { $_.CommandLine -and $_.CommandLine -like "*Tunel-PC.ps1*" }
    foreach ($v in $viejos) {
        Stop-Process -Id $v.ProcessId -Force -ErrorAction SilentlyContinue
    }
} catch { }

Read-Host "  Pulsa Enter para cerrar"
