# AntiGem - Comprobar que el proxy sale por la VPN del PC
#
# Sirve con cualquier VPN de escritorio (PIA, AdGuard VPN, etc.), siempre que
# sea la app de Windows y no la extension del navegador.
#
# Compara la IP con la que sale el proxy con la IP de casa del PC. Solo si son
# distintas el proxy esta usando la VPN.
#
# Uso:  Comprobar-PIA-Proxy.bat
#       Comprobar-PIA-Proxy.bat -IpCasa 152.207.216.120
#
# -IpCasa es la IP publica SIN VPN (la que ve el telefono sin VPN). Si no la
# pasas, se lee del archivo ip-casa.txt que este script crea a tu lado la
# primera vez que la indicas.
#
#      powershell -ExecutionPolicy Bypass -File Comprobar-PIA-Proxy.ps1 -Puerto 8888

param(
  [int]$Puerto = 8888,
  [string]$IpCasa = "",
  [string]$IpiVpn = ""
)

$ErrorActionPreference = "Continue"
$linea = "=============================================="
$proxy = "http://127.0.0.1:$Puerto"
$raiz = Split-Path -Parent $MyInvocation.MyCommand.Path
$archivoCasa = Join-Path $raiz "ip-casa.txt"

# La IP de casa se puede guardar una vez.
if (-not $IpCasa -and (Test-Path $archivoCasa)) {
  try { $IpCasa = ([string](Get-Content $archivoCasa -ErrorAction Stop | Select-Object -First 1)).Trim() } catch { }
}
if ($IpCasa) {
  try { Set-Content -Path $archivoCasa -Value $IpCasa.Trim() -Encoding ASCII } catch { }
}

Write-Host ""
Write-Host $linea
Write-Host "  AntiGem - Comprobar proxy y VPN"
Write-Host $linea
Write-Host ""

# 1. El proxy responde?
$info = $null
try {
  $info = Invoke-RestMethod -Uri "$proxy/__proxyinfo" -TimeoutSec 6 -UseBasicParsing
} catch { }

if ($info -eq $null) {
  Write-Host "  El proxy no responde en $proxy." -ForegroundColor Red
  Write-Host ""
  Write-Host "  Arrancalo con Iniciar-Proxy-VPN.bat y vuelve a ejecutar esta prueba."
  Write-Host $linea
  exit 1
}

# 2. IP directa del PC (sin pasar por el proxy).
$directa = ""
try {
  $r = Invoke-RestMethod -Uri "https://icanhazip.com" -TimeoutSec 12 -UseBasicParsing
  $directa = ([string]$r).Trim()
} catch { }

# 3. IP saliendo por el proxy.
$via = ""
try {
  $r = Invoke-RestMethod -Uri "https://icanhazip.com" -Proxy $proxy -TimeoutSec 20 -UseBasicParsing
  $via = ([string]$r).Trim()
} catch { }

# 4. Ruta principal del PC (informativo).
$rutaNombre = "no detectada"
$rutaEsVpn = $false
try {
  $ruta = Get-NetRoute -DestinationPrefix "0.0.0.0/0" -ErrorAction Stop |
    Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
  $ad = Get-NetAdapter -InterfaceIndex $ruta.InterfaceIndex -ErrorAction Stop
  $rutaNombre = "$($ad.Name) - $($ad.InterfaceDescription)"
  if ($rutaNombre -match "(?i)pia|private internet|wireguard|wintun|tap|vpn|adguard") { $rutaEsVpn = $true }
} catch { }

# 5. Programas de VPN en ejecucion (PIA, AdGuard, etc.).
$vpnProcesos = @()
try {
  $vpnProcesos = @(Get-Process -ErrorAction SilentlyContinue |
    Where-Object { $_.ProcessName -match "(?i)^(pia|adguard|openvpn|wireguard|nordvpn|expressvpn|surfshark|proton|windscribe)" } |
    Select-Object -ExpandProperty ProcessName -Unique)
} catch { }

# 6. PIA: si esta, se puede leer su estado real y el Split Tunnel.
$piactl = ""
$candidatos = @()
if ($env:ProgramFiles) {
  $candidatos += (Join-Path $env:ProgramFiles "Private Internet Access\piactl.exe")
}
if (${env:ProgramFiles(x86)}) {
  $candidatos += (Join-Path ${env:ProgramFiles(x86)} "Private Internet Access\piactl.exe")
}
foreach ($c in $candidatos) {
  if (Test-Path $c) { $piactl = $c; break }
}
if (-not $piactl) {
  $cmd = Get-Command piactl.exe -ErrorAction SilentlyContinue
  if ($cmd) { $piactl = $cmd.Source }
}

$piaEstado = ""
$piaSplit = $null
if ($piactl) {
  try { $piaEstado = ([string](& $piactl get connectionstate 2>$null | Select-Object -First 1)).Trim() } catch { }
  try {
    $obj = ((& $piactl --unstable dump daemon-settings 2>$null | Out-String) | ConvertFrom-Json)
    if ($null -ne $obj.splitTunnelEnabled) { $piaSplit = [bool]$obj.splitTunnelEnabled }
  } catch { }
}

# 7. Adaptadores con IPv4.
$ads = @()
try {
  $ads = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
    Where-Object { $_.IPAddress -notlike "127.*" -and $_.IPAddress -notlike "169.254.*" } |
    ForEach-Object {
      $desc = ""
      try { $desc = (Get-NetAdapter -InterfaceIndex $_.InterfaceIndex -ErrorAction Stop).InterfaceDescription } catch { }
      "{0}  {1}   {2}" -f $_.InterfaceAlias, $_.IPAddress, $desc
    })
} catch { }

Write-Host "  IP del PC sin proxy:      $(if ($directa) { $directa } else { 'no disponible' })"
Write-Host "  IP del PC por el proxy:   $(if ($via) { $via } else { 'no disponible' })"
Write-Host "  IP que declara el proxy:  $($info.salida)"
Write-Host "  IP de casa (sin VPN):     $(if ($IpCasa) { $IpCasa } else { 'sin indicar' })"
Write-Host "  Ruta principal:           $rutaNombre  $(if ($rutaEsVpn) { '(VPN)' } else { '(NO es VPN)' })"
if ($vpnProcesos.Count -gt 0) {
  Write-Host "  VPN en ejecucion:         $($vpnProcesos -join ', ')"
} else {
  Write-Host "  VPN en ejecucion:         ninguna detectada" -ForegroundColor Yellow
}
if ($piactl) {
  Write-Host "  PIA (app):                $piactl"
  Write-Host "  PIA estado:               $(if ($piaEstado) { $piaEstado } else { 'no se pudo leer' })"
  if ($null -eq $piaSplit) {
    Write-Host "  PIA Split Tunnel:         no se pudo leer"
  } elseif ($piaSplit) {
    Write-Host "  PIA Split Tunnel:         ACTIVADO (puede dejar PowerShell fuera de la VPN)" -ForegroundColor Yellow
  } else {
    Write-Host "  PIA Split Tunnel:         desactivado"
  }
}
if ($ads.Count -gt 0) {
  Write-Host ""
  Write-Host "  Adaptadores con IPv4:"
  foreach ($a in $ads) { Write-Host "    $a" }
}
Write-Host ""

# 8. Veredicto.
#    Lo unico que importa es con que IP sale el proxy. Si esa IP es distinta de
#    la de casa, el proxy esta pasando por la VPN.
$ok = $false
$motivo = ""

if ($IpiVpn) {
  if ($via -and $via -eq $IpiVpn.Trim()) {
    $ok = $true
    $motivo = "el proxy sale por la IP de VPN indicada ($via)"
  } else {
    $motivo = "el proxy sale por '$via' y la IP de VPN indicada es '$IpiVpn'"
  }
} elseif ($IpCasa) {
  if (-not $via) {
    $motivo = "el proxy no devolvio su IP de salida"
  } elseif ($via -eq $IpCasa.Trim()) {
    $motivo = "el proxy sale por la IP de casa ($via): la VPN no lo esta cubriendo"
  } elseif ($directa -and $via -ne $directa) {
    $ok = $true
    $motivo = "el proxy sale por $via, distinta de la de casa y de la ruta normal del PC"
  } else {
    $ok = $true
    $motivo = "el proxy sale por $via, distinta de la IP de casa"
  }
} else {
  $motivo = "falta la IP de casa para poder confirmarlo"
}

if ($ok) {
  Write-Host "  RESULTADO: OK. El proxy sale por la VPN." -ForegroundColor Green
  Write-Host "  $motivo"
  Write-Host ""
  if (-not $IpCasa) {
    Write-Host "  Guarda tu IP de casa para la proxima vez:"
    Write-Host "    Comprobar-PIA-Proxy.bat -IpCasa TU-IP-DE-CASA"
    Write-Host ""
  }
  Write-Host "  Prueba final desde el telefono: bash probar-proxy.sh"
  Write-Host $linea
  exit 0
}

Write-Host "  RESULTADO: el proxy NO esta confirmado por la VPN." -ForegroundColor Red
Write-Host "  $motivo"
Write-Host ""

if (-not $IpCasa -and -not $IpiVpn) {
  Write-Host "  Averigua tu IP de casa: apaga la VPN un momento y abre"
  Write-Host "  https://icanhazip.com en el navegador. Despues:"
  Write-Host "    Comprobar-PIA-Proxy.bat -IpCasa TU-IP-DE-CASA"
  Write-Host "  (se guarda en ip-casa.txt y no hay que repetirla)"
} elseif ($vpnProcesos.Count -eq 0) {
  Write-Host "  No hay ninguna app de VPN en ejecucion en el PC."
  Write-Host "  La extension del navegador NO sirve: hace falta la app de escritorio"
  Write-Host "  (PIA, AdGuard VPN, etc.) conectada."
} else {
  Write-Host "  La VPN del PC esta encendida, pero el proxy no pasa por ella."
  Write-Host "  Suele ser por exclusiones de la VPN:"
  Write-Host "   - PIA: Settings -> Split Tunnel -> desactivado (o anade Windows PowerShell)."
  Write-Host "     Tambien puedes ejecutar Desactivar-SplitTunnel.bat."
  Write-Host "   - AdGuard VPN: Exclusions -> Apps -> que no este Windows PowerShell, y"
  Write-Host "     modo GENERAL (VPN para todas las apps), no 'solo las de la lista'."
  Write-Host "   - Comprueba tambien que la VPN este en modo VPN, no en modo SOCKS5."
  Write-Host "  Despues CIERRA y vuelve a abrir Iniciar-Proxy-VPN.bat."
}

Write-Host ""
Write-Host "  Alternativa: si sabes la IP de la VPN, pasala directamente:"
Write-Host "    Comprobar-PIA-Proxy.bat -IpiVpn 212.227.226.242"
Write-Host $linea
exit 2
