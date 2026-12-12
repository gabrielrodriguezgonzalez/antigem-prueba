# AntiGem PC Connector - lanzador para Windows
#
# 1. Comprueba que el telefono responde.
# 2. Abre un puerto local seguro (127.0.0.1) que reenvia al telefono.
# 3. Abre Chrome/Edge en esa direccion para poder elegir una carpeta del PC.
#
# No necesita instalar nada: usa PowerShell, incluido en Windows 10/11.
#
# Tambien acepta una IP concreta:
#   Conectar-PC.bat -Ip 192.168.1.50
#   (o la IP de la VPN, si el telefono y el PC estan dentro de la misma VPN)

param(
    [Alias("Ip")][string]$Direccion = ""
)

$ErrorActionPreference = "Stop"

$dir      = Split-Path -Parent $MyInvocation.MyCommand.Path
$ipFile   = Join-Path $dir "telefono.txt"
$portFile = Join-Path $dir "puerto.txt"
$pidFile  = Join-Path $dir "tunel.pid"
$tunel    = Join-Path $dir "Tunel-PC.ps1"

# Funciones comunes (puertos, salud, proxy, direcciones y limpieza).
. (Join-Path $dir "Common.ps1")

function Escribir-Titulo {
    Write-Host ""
    Write-Host "  AntiGem PC Connector" -ForegroundColor Cyan
    Write-Host "  --------------------" -ForegroundColor Cyan
    Write-Host ""
}

# El proxy VPN del PC es lo que hace que los modelos salgan por la VPN aunque
# el telefono no tenga VPN. Se arranca desde aqui para no tener que abrir
# Iniciar-Proxy-VPN.bat a mano: solo queda escribir la clave en el navegador.
function Asegurar-Proxy {
    $proxyPuerto = 8888
    $info = Leer-ProxyLocal $proxyPuerto
    if ($info) {
        Write-Host "  Proxy VPN del PC: ya estaba activo en el puerto $proxyPuerto." -ForegroundColor Gray
        return $true
    }

    $iniciarProxy = Join-Path $dir "Iniciar-Proxy-VPN.bat"
    if (-not (Test-Path $iniciarProxy)) {
        Write-Host "  No encuentro Iniciar-Proxy-VPN.bat junto a este lanzador." -ForegroundColor Yellow
        return $false
    }

    Write-Host ""
    Write-Host "  Arrancando el proxy VPN del PC..." -ForegroundColor Cyan
    Write-Host "  Deja abierta la ventana 'AntiGem - Proxy VPN'." -ForegroundColor Gray
    try {
        Start-Process -FilePath $iniciarProxy -WorkingDirectory $dir | Out-Null
    } catch {
        Write-Host "  No se pudo arrancar el proxy: $($_.Exception.Message)" -ForegroundColor Yellow
        return $false
    }

    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 500
        $info = Leer-ProxyLocal $proxyPuerto
        if ($info) {
            Write-Host "  Proxy VPN listo: puerto $proxyPuerto (salida $($info.salida))." -ForegroundColor Green
            return $true
        }
    }

    Write-Host "  El proxy no respondio todavia. Revisa la ventana 'AntiGem - Proxy VPN'." -ForegroundColor Yellow
    return $false
}

Escribir-Titulo

$puerto = 4096
if (Test-Path $portFile) {
    $t = (Get-Content $portFile -Raw).Trim()
    if ($t -match "^\d+$") { $puerto = [int]$t }
}

# Puede haber varias direcciones guardadas: la Wi-Fi, la de la VPN, etc.
# Se prueban todas hasta que una responda.
$candidatas = New-Object System.Collections.ArrayList
function Agregar-Candidata([string]$valor) {
    foreach ($parte in ($valor -split "[,\s;]+")) {
        $limpia = $parte.Trim()
        if (-not [string]::IsNullOrWhiteSpace($limpia) -and -not $candidatas.Contains($limpia)) {
            [void]$candidatas.Add($limpia)
        }
    }
}

Agregar-Candidata $Direccion
if (Test-Path $ipFile) {
    foreach ($linea in (Get-Content $ipFile)) { Agregar-Candidata $linea }
}

$ok = $false
$version = 0
$detalle = ""
$ip = ""
$base = ""

for ($intento = 1; $intento -le 3; $intento++) {
    if ($candidatas.Count -eq 0) {
        # Auto-descubrimiento en LAN: evita escribir la IP a mano la primera vez.
        Write-Host "  Buscando AntiGem en la red local (Wi-Fi)…" -ForegroundColor Gray
        $descubierto = Buscar-TelefonoEnLAN $puerto 250
        if ($descubierto) {
            $ip = $descubierto.IP
            $puerto = $descubierto.Puerto
            $base = "http://$ip:$puerto/"
            $ok = $true
            $datos = $descubierto.Salud
            if ($datos.version) { $version = [int]$datos.version }
            if ($datos.opencode -ne $true) {
                Write-Host ""
                Write-Host "  El conector responde, pero OpenCode no esta activo." -ForegroundColor Yellow
                Write-Host "  Abre OpenCode dentro de AntiGem en el telefono y vuelve a intentarlo." -ForegroundColor Yellow
            }
            Write-Host ""
            Write-Host "  Telefono encontrado automaticamente en $ip:$puerto" -ForegroundColor Green
            break
        }

        Write-Host "  No se encontro ningun telefono Automaticamente." -ForegroundColor Yellow
        Write-Host "  Escribe la IP que muestra el telefono al iniciar el conector."
        Write-Host "  Ejemplo: 192.168.1.50"
        Write-Host "  Si hay VPN, vale la IP de la VPN que muestra bash estado.sh."
        Write-Host ""
        $nueva = (Read-Host "  IP del telefono").Trim()
        if ([string]::IsNullOrWhiteSpace($nueva)) {
            Write-Host ""
            Write-Host "  No escribiste ninguna IP. Nada que hacer." -ForegroundColor Yellow
            Read-Host "  Pulsa Enter para cerrar"
            exit 1
        }
        Agregar-Candidata $nueva
    }

    foreach ($cand in @($candidatas)) {
        $par = Convertir-Direccion $cand $puerto
        if (-not $par) {
            Write-Host "  La direccion no parece valida: $cand" -ForegroundColor Yellow
            continue
        }
        $intentoBase = "http://$($par.Host):$($par.Puerto)/"
        Write-Host "  Comprobando el telefono en $intentoBase ..." -ForegroundColor Gray
        try {
            $r = Invoke-WebRequest -UseBasicParsing -Uri "${intentoBase}__health" -TimeoutSec 6
            if ($r.StatusCode -eq 200) {
                $datos = $r.Content | ConvertFrom-Json
                if ($datos.conector -eq $true) {
                    $ok = $true
                    $ip = $par.Host
                    $puerto = $par.Puerto
                    $base = $intentoBase
                    if ($datos.version) { $version = [int]$datos.version }
                    if ($datos.opencode -ne $true) {
                        Write-Host ""
                        Write-Host "  El conector responde, pero OpenCode no esta activo." -ForegroundColor Yellow
                        Write-Host "  Abre OpenCode dentro de AntiGem en el telefono y vuelve a intentarlo." -ForegroundColor Yellow
                    }
                    break
                }
            }
        } catch {
            $detalle = $_.Exception.Message
        }
    }

    if ($ok) { break }

    Write-Host ""
    Write-Host "  No respondio ninguna de estas direcciones:" -ForegroundColor Yellow
    foreach ($c in $candidatas) { Write-Host "    - $c" -ForegroundColor DarkGray }
    Write-Host ""
    $nueva = (Read-Host "  Otra IP del telefono (Enter para salir)").Trim()
    if ([string]::IsNullOrWhiteSpace($nueva)) { break }
    $candidatas.Clear()
    Agregar-Candidata $nueva
}

if (-not $ok) {
    Write-Host ""
    Write-Host "  No se pudo conectar con el telefono." -ForegroundColor Red
    Write-Host ""
    Write-Host "  Revisa esto:" -ForegroundColor Yellow
    Write-Host "   1. El telefono y el PC deben estar en la misma Wi-Fi."
    Write-Host "   2. AntiGem debe seguir abierto en el telefono."
    Write-Host "   3. El conector debe estar iniciado (bash iniciar.sh)."
    Write-Host "   4. La IP debe ser la actual: en el telefono, bash estado.sh."
    Write-Host ""

    # Si el PC tiene una VPN activa, puede estar bloqueando la red local.
    $vpnPC = $null
    try {
        $vpnPC = Get-NetAdapter -ErrorAction Stop | Where-Object {
            $_.Status -eq "Up" -and
            $_.InterfaceDescription -match "VPN|WireGuard|TAP|OpenVPN|Tailscale|ZeroTier|Wintun"
        }
    } catch { }
    if ($vpnPC) {
        Write-Host "  Hay una VPN activa en el PC:" -ForegroundColor Yellow
        foreach ($v in $vpnPC) { Write-Host "   - $($v.Name): $($v.InterfaceDescription)" -ForegroundColor DarkGray }
        Write-Host "  Permite el acceso a la red local en esa VPN (split tunneling) o"
        Write-Host "  apagala mientras uses el conector."
        Write-Host "  Si el telefono tambien esta en la VPN, usa su IP de VPN (bash estado.sh)."
        Write-Host ""
    }

    if ($detalle) { Write-Host "  Detalle: $detalle" -ForegroundColor DarkGray }
    Write-Host ""
    Write-Host "  Direcciones guardadas en: $ipFile" -ForegroundColor DarkGray
    Write-Host "  Puedes editarlo (una IP por linea) o lanzar:" -ForegroundColor DarkGray
    Write-Host "  Conectar-PC.bat -Ip 10.0.0.5" -ForegroundColor DarkGray
    Read-Host "  Pulsa Enter para cerrar"
    exit 1
}

# Guardar la que funciono primero y conservar las demas candidatas
# (Wi-Fi, VPN...). Asi un cambio de red no borra las alternativas.
$guardar = @($ip)
foreach ($c in $candidatas) {
    $parGuardar = Convertir-Direccion $c $puerto
    if (-not $parGuardar) { continue }
    if ($parGuardar.Host -ne $ip) { $guardar += $parGuardar.Host }
}
Set-Content -Path $ipFile -Value ($guardar -join "`n")
Set-Content -Path $portFile -Value $puerto -NoNewline


if ($version -lt 3) {
    Write-Host ""
    Write-Host "  Aviso: el conector del telefono es antiguo (version $version)." -ForegroundColor Yellow
    Write-Host "  Copia de nuevo la carpeta 'PC conector' al telefono para tener la interfaz nueva." -ForegroundColor Yellow
}

if (-not (Test-Path $tunel)) {
    Write-Host ""
    Write-Host "  Falta el archivo Tunel-PC.ps1 junto a este lanzador." -ForegroundColor Red
    Read-Host "  Pulsa Enter para cerrar"
    exit 1
}

# Cerrar un tunel anterior evita quedarse con la IP antigua o el puerto ocupado.
Parar-TunelAnterior $pidFile

Write-Host "  Abriendo la conexion local segura..." -ForegroundColor Gray

$local = 0
$relay = $null

foreach ($p in 4096..4110) {
    # Si otro programa ocupa el puerto, se prueba el siguiente.
    if (Probar-PuertoLocal $p) { continue }

    $argumentos = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-WindowStyle", "Hidden",
        "-File", "`"$tunel`"",
        "-LocalPort", "$p",
        "-RemoteHost", "`"$ip`"",
        "-RemotePort", "$puerto"
    )

    try {
        $relay = Start-Process -FilePath "powershell.exe" -ArgumentList $argumentos -WindowStyle Hidden -PassThru
    } catch {
        $relay = $null
        continue
    }

    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        $salud = Leer-SaludLocal $p
        if ($salud -and $salud.conector -eq $true) {
            $local = $p
            break
        }
        if ($relay.HasExited) { break }
    }

    if ($local -ne 0) { break }

    if ($relay -and -not $relay.HasExited) {
        Stop-Process -Id $relay.Id -Force -ErrorAction SilentlyContinue
    }
    $relay = $null
}

if ($local -eq 0) {
    Write-Host ""
    Write-Host "  No se pudo abrir un puerto local para la conexion segura." -ForegroundColor Red
    Write-Host "  Cierra otros programas que usen los puertos 4096 a 4110 y reintenta." -ForegroundColor Yellow
    $logTunel = Join-Path $dir "tunel.log"
    if (Test-Path $logTunel) {
        Write-Host ""
        Write-Host "  Ultimas lineas de tunel.log:" -ForegroundColor DarkGray
        Get-Content $logTunel -Tail 8 -ErrorAction SilentlyContinue | ForEach-Object {
            Write-Host "    $_" -ForegroundColor DarkGray
        }
    }
    Read-Host "  Pulsa Enter para cerrar"
    exit 1
}

if ($relay -and -not $relay.HasExited) {
    Set-Content -Path $pidFile -Value $relay.Id -NoNewline
}

$enlace = "http://127.0.0.1:${local}/?preguntar=1"

Write-Host ""
Write-Host "  Conexion correcta." -ForegroundColor Green
Write-Host "  Direccion local: http://127.0.0.1:$local" -ForegroundColor Gray
Write-Host ""

# Un solo lanzador: telefono + proxy VPN del PC. Si el proxy ya estaba
# abierto no se toca; si no, se abre su ventana ahora.
[void](Asegurar-Proxy)

Write-Host ""
Write-Host "  Se abre el navegador y se pregunta en que carpeta del telefono trabajar." -ForegroundColor Gray
Write-Host "  En la pestana 'PC' puedes vincular una carpeta real de Windows." -ForegroundColor Gray
Write-Host "  Escribe la clave de acceso que muestra el telefono (bash estado.sh)." -ForegroundColor Gray
Write-Host "  La conexion local sigue abierta aunque cierres esta ventana." -ForegroundColor DarkGray
Write-Host "  Para cerrarla: Desconectar-PC.bat" -ForegroundColor DarkGray
Write-Host ""

Start-Process $enlace
