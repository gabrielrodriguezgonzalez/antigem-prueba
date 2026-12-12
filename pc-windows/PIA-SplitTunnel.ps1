# AntiGem - Encender o apagar el Split Tunnel de PIA
#
# El Split Tunnel decide que programas de Windows se quedan fuera de la VPN.
# Si esta activado, el proxy (que corre en PowerShell) puede quedar fuera y
# salir por la IP de casa, y despues los modelos siguen geobloqueados.
#
# Esto usa "piactl", la herramienta que ya viene con la app de PIA para
# Windows. No instala nada ni toca archivos de PIA a mano.
#
# Uso:
#   Desactivar-SplitTunnel.bat              -> apaga el Split Tunnel
#   Desactivar-SplitTunnel.bat -Estado      -> solo muestra como esta
#   Desactivar-SplitTunnel.bat -Activar     -> lo vuelve a encender
#
#   powershell -ExecutionPolicy Bypass -File PIA-SplitTunnel.ps1

param(
  [switch]$Activar,
  [switch]$Estado
)

$ErrorActionPreference = "Continue"
$linea = "=============================================="

function Buscar-Piactl {
  $rutas = @()
  if ($env:ProgramFiles) {
    $rutas += (Join-Path $env:ProgramFiles "Private Internet Access\piactl.exe")
  }
  if (${env:ProgramFiles(x86)}) {
    $rutas += (Join-Path ${env:ProgramFiles(x86)} "Private Internet Access\piactl.exe")
  }
  foreach ($r in $rutas) {
    if (Test-Path $r) { return $r }
  }
  $cmd = Get-Command piactl.exe -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  return ""
}

function Leer-Split($piactl) {
  try {
    $texto = (& $piactl --unstable dump daemon-settings 2>$null | Out-String)
    $obj = $texto | ConvertFrom-Json
    if ($null -ne $obj.splitTunnelEnabled) { return [bool]$obj.splitTunnelEnabled }
  } catch { }
  return $null
}

function Leer-Estado($piactl) {
  try {
    return ([string](& $piactl get connectionstate 2>$null | Select-Object -First 1)).Trim()
  } catch { }
  return ""
}

Write-Host ""
Write-Host $linea
Write-Host "  AntiGem - Split Tunnel de PIA"
Write-Host $linea
Write-Host ""

$piactl = Buscar-Piactl
if (-not $piactl) {
  Write-Host "  No encuentro la app de PIA en este PC." -ForegroundColor Red
  Write-Host ""
  Write-Host "  La extension de Chrome no sirve para esto: hace falta la app de"
  Write-Host "  PIA para Windows (la misma cuenta). Instalala, conectala y repite."
  Write-Host $linea
  exit 1
}

Write-Host "  App de PIA:    $piactl"

$conexion = Leer-Estado $piactl
if ($conexion) { Write-Host "  Estado:        $conexion" }

$antes = Leer-Split $piactl
if ($null -eq $antes) {
  Write-Host "  Split Tunnel:  no se pudo leer" -ForegroundColor Yellow
} elseif ($antes) {
  Write-Host "  Split Tunnel:  ACTIVADO" -ForegroundColor Yellow
} else {
  Write-Host "  Split Tunnel:  desactivado" -ForegroundColor Green
}
Write-Host ""

if ($Estado) {
  Write-Host "  (solo comprobacion: no se ha cambiado nada)"
  Write-Host $linea
  exit 0
}

$quiere = -not $Activar
if ($null -ne $antes -and $antes -eq $quiere) {
  if ($quiere) {
    Write-Host "  Ya estaba desactivado. No hay que hacer nada." -ForegroundColor Green
  } else {
    Write-Host "  Ya estaba activado. No hay que hacer nada." -ForegroundColor Green
  }
  Write-Host ""
  Write-Host "  Recuerda cerrar y volver a abrir Iniciar-Proxy-VPN.bat para que"
  Write-Host "  el proxy arranque con el cambio ya aplicado."
  Write-Host $linea
  exit 0
}

$valor = if ($quiere) { "true" } else { "false" }
$json = '{\"splitTunnelEnabled\":' + $valor + '}'

Write-Host "  Aplicando cambio (esto puede tardar unos segundos)..."
$salida = & $piactl --unstable applysettings $json 2>&1
$codigo = $LASTEXITCODE
if ($salida) { $salida | ForEach-Object { Write-Host "  piactl: $_" } }

Start-Sleep -Seconds 2
$despues = Leer-Split $piactl
Write-Host ""

if ($null -ne $despues -and $despues -eq $quiere) {
  if ($quiere) {
    Write-Host "  LISTO: el Split Tunnel esta desactivado." -ForegroundColor Green
  } else {
    Write-Host "  LISTO: el Split Tunnel esta activado." -ForegroundColor Green
  }
  Write-Host ""
  Write-Host "  Ahora CIERRA Iniciar-Proxy-VPN.bat y vuelve a abrirlo, y despues"
  Write-Host "  ejecuta Comprobar-PIA-Proxy.bat. Debe decir:"
  Write-Host "    RESULTADO: OK. El proxy sale por PIA."
  Write-Host $linea
  exit 0
}

Write-Host "  No he podido confirmar el cambio." -ForegroundColor Red
if ($codigo) { Write-Host "  piactl termino con codigo $codigo." }
Write-Host ""
Write-Host "  Prueba a ejecutar este .bat como administrador (clic derecho ->"
Write-Host "  Ejecutar como administrador)."
Write-Host "  Si sigue igual, hazlo a mano en PIA:"
Write-Host "    Settings (engranaje) -> Split Tunnel -> desactivar."
Write-Host $linea
exit 2
