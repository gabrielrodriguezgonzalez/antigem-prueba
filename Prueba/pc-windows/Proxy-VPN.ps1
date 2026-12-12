# AntiGem - Proxy VPN para modelos
#
# Se ejecuta en el PC (Windows) mientras la VPN (PIA) esta conectada.
# El telefono le manda las peticiones a los modelos; el proxy las saca a
# Internet por la VPN del PC. Asi el telefono puede estar SIN VPN y la Wi-Fi
# sigue funcionando para la pagina del conector.
#
# Uso normal: doble clic en Iniciar-Proxy-VPN.bat
# Manual:     powershell -ExecutionPolicy Bypass -File Proxy-VPN.ps1
# Opciones:   -Puerto 8888   -Clave "algo"

param(
  [int]$Puerto = 8888,
  [string]$Clave = ""
)

$ErrorActionPreference = "Stop"
$raiz = Split-Path -Parent $MyInvocation.MyCommand.Path
$pidArchivo = Join-Path $raiz "proxy-vpn.pid"
$linea = "=============================================="

Write-Host ""
Write-Host $linea
Write-Host "  AntiGem - Proxy VPN (modelos por la VPN del PC)"
Write-Host $linea
Write-Host ""

# ---------------------------------------------------------------------------
# Codigo del proxy (se compila en memoria; no instala nada).
# ---------------------------------------------------------------------------
$codigo = @'
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

public class AntiGemProxy
{
    private TextWriter _salida;
    private string _clave = "";
    private TcpListener _escucha;
    private bool _parado;
    private string _ipCache = "";
    private DateTime _ipCuando = DateTime.MinValue;
    private readonly object _candado = new object();

    private int _puerto = 0;

    public AntiGemProxy(TextWriter salida)
    {
        _salida = TextWriter.Synchronized(salida);
    }

    public void Iniciar(int puerto, string clave)
    {
        _puerto = puerto;
        _clave = clave == null ? "" : clave;
        _escucha = new TcpListener(IPAddress.Any, puerto);
        _escucha.Start();
        Thread hilo = new Thread(Aceptar);
        hilo.IsBackground = true;
        hilo.Start();
    }

    public void Parar()
    {
        _parado = true;
        try { if (_escucha != null) _escucha.Stop(); } catch { }
    }

    private void Escribir(string texto)
    {
        try { _salida.WriteLine(texto); } catch { }
    }

    private void Aceptar()
    {
        while (!_parado)
        {
            TcpClient cliente;
            try { cliente = _escucha.AcceptTcpClient(); }
            catch { break; }
            Thread hilo = new Thread(delegate() { Atender(cliente); });
            hilo.IsBackground = true;
            hilo.Start();
        }
    }

    private void Atender(TcpClient cliente)
    {
        string de = "?";
        try
        {
            de = cliente.Client.RemoteEndPoint.ToString();
            cliente.NoDelay = true;
            using (cliente)
            using (NetworkStream flujo = cliente.GetStream())
            {
                string cabecera = LeerCabecera(flujo);
                if (cabecera == null) return;

                string[] lineas = cabecera.Split(new string[] { "\r\n" }, StringSplitOptions.None);
                string[] partes = lineas[0].Split(' ');
                if (partes.Length < 3) return;

                string metodo = partes[0];
                string destino = partes[1];

                // Informacion para la prueba desde el telefono.
                // Va antes de la clave para que la comprobacion funcione
                // tambien cuando el proxy tiene contrasena.
                if (metodo == "GET" && destino.EndsWith("/__proxyinfo"))
                {
                    string salida = IpPublica();
                    string cuerpo = "{\"ok\":true,\"salida\":\"" + salida + "\",\"puerto\":" + _puerto + "}";
                    byte[] bytes = Encoding.UTF8.GetBytes(cuerpo);
                    string cabeza = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" +
                        "Content-Length: " + bytes.Length + "\r\nConnection: close\r\n\r\n";
                    byte[] cb = Encoding.UTF8.GetBytes(cabeza);
                    flujo.Write(cb, 0, cb.Length);
                    flujo.Write(bytes, 0, bytes.Length);
                    flujo.Flush();
                    return;
                }

                if (!Autorizado(lineas))
                {
                    Escribir("[" + DateTime.Now.ToString("HH:mm:ss") + "] " + de + " rechazado (clave)");
                    Responder(flujo, "407 Proxy Authentication Required",
                        "Proxy-Authenticate: Basic realm=\"AntiGem\"\r\n");
                    return;
                }

                if (metodo == "CONNECT")
                {
                    string host;
                    int puerto;
                    Separar(destino, out host, out puerto);
                    Escribir("[" + DateTime.Now.ToString("HH:mm:ss") + "] " + de + "  CONNECT " + host + ":" + puerto);

                    TcpClient arriba;
                    try { arriba = Conectar(host, puerto, 10000); }
                    catch (Exception e)
                    {
                        Escribir("  ERROR " + host + ":" + puerto + " -> " + Mensaje(e));
                        Responder(flujo, "502 Bad Gateway", "");
                        return;
                    }

                    using (arriba)
                    {
                        byte[] ok = Encoding.ASCII.GetBytes("HTTP/1.1 200 Connection Established\r\n\r\n");
                        flujo.Write(ok, 0, ok.Length);
                        flujo.Flush();
                        NetworkStream otro = arriba.GetStream();
                        Task a = Copiar(otro, flujo);
                        Task b = Copiar(flujo, otro);
                        Task.WaitAny(new Task[] { a, b });
                    }
                }
                else if (destino.StartsWith("http://", StringComparison.OrdinalIgnoreCase))
                {
                    Uri uri;
                    if (!Uri.TryCreate(destino, UriKind.Absolute, out uri))
                    {
                        Responder(flujo, "400 Bad Request", "");
                        return;
                    }
                    Escribir("[" + DateTime.Now.ToString("HH:mm:ss") + "] " + de + "  " + metodo + " " + uri.Host);

                    TcpClient arriba;
                    try { arriba = Conectar(uri.Host, uri.Port, 10000); }
                    catch (Exception e)
                    {
                        Escribir("  ERROR " + uri.Host + " -> " + Mensaje(e));
                        Responder(flujo, "502 Bad Gateway", "");
                        return;
                    }

                    using (arriba)
                    {
                        StringBuilder peticion = new StringBuilder();
                        peticion.Append(metodo + " " + uri.PathAndQuery + " HTTP/1.1\r\n");
                        for (int i = 1; i < lineas.Length; i++)
                        {
                            string l = lineas[i];
                            if (l.Length == 0) continue;
                            string bajo = l.ToLowerInvariant();
                            if (bajo.StartsWith("proxy-")) continue;
                            if (bajo.StartsWith("connection:")) continue;
                            peticion.Append(l + "\r\n");
                        }
                        peticion.Append("Connection: close\r\n\r\n");
                        byte[] bytes = Encoding.UTF8.GetBytes(peticion.ToString());
                        NetworkStream otro = arriba.GetStream();
                        otro.Write(bytes, 0, bytes.Length);
                        otro.Flush();
                        Task a = Copiar(otro, flujo);
                        Task b = Copiar(flujo, otro);
                        Task.WaitAny(new Task[] { a, b });
                    }
                }
                else
                {
                    Responder(flujo, "400 Bad Request", "");
                }
            }
        }
        catch (Exception e)
        {
            Escribir("[" + DateTime.Now.ToString("HH:mm:ss") + "] " + de + "  error: " + Mensaje(e));
        }
    }

    private static string Mensaje(Exception e)
    {
        Exception basee = e;
        while (basee.InnerException != null) basee = basee.InnerException;
        return basee.Message;
    }

    private bool Autorizado(string[] lineas)
    {
        if (_clave.Length == 0) return true;
        for (int i = 0; i < lineas.Length; i++)
        {
            string l = lineas[i];
            if (!l.StartsWith("Proxy-Authorization:", StringComparison.OrdinalIgnoreCase)) continue;
            string valor = l.Substring(l.IndexOf(':') + 1).Trim();
            if (!valor.StartsWith("Basic ", StringComparison.OrdinalIgnoreCase)) return false;
            try
            {
                string claro = Encoding.UTF8.GetString(Convert.FromBase64String(valor.Substring(6).Trim()));
                int dos = claro.IndexOf(':');
                string pass = dos >= 0 ? claro.Substring(dos + 1) : claro;
                return string.Equals(pass, _clave, StringComparison.Ordinal);
            }
            catch { return false; }
        }
        return false;
    }

    private static void Separar(string destino, out string host, out int puerto)
    {
        host = destino;
        puerto = 443;
        if (destino.StartsWith("["))
        {
            int cierre = destino.IndexOf(']');
            if (cierre > 1)
            {
                host = destino.Substring(1, cierre - 1);
                int dos = cierre + 1;
                if (dos < destino.Length && destino[dos] == ':')
                {
                    int p;
                    if (int.TryParse(destino.Substring(dos + 1), out p)) puerto = p;
                }
                return;
            }
        }
        int i = destino.LastIndexOf(':');
        if (i > 0 && i < destino.Length - 1)
        {
            host = destino.Substring(0, i);
            int p;
            if (int.TryParse(destino.Substring(i + 1), out p)) puerto = p;
        }
    }

    private static TcpClient Conectar(string host, int puerto, int ms)
    {
        TcpClient cliente = new TcpClient();
        Task tarea = cliente.ConnectAsync(host, puerto);
        if (!tarea.Wait(ms))
        {
            try { cliente.Close(); } catch { }
            throw new TimeoutException("tiempo agotado");
        }
        if (tarea.IsFaulted && tarea.Exception != null)
        {
            try { cliente.Close(); } catch { }
            throw tarea.Exception.GetBaseException();
        }
        cliente.NoDelay = true;
        return cliente;
    }

    private static Task Copiar(Stream origen, Stream destino)
    {
        return origen.CopyToAsync(destino);
    }

    private static string LeerCabecera(Stream flujo)
    {
        byte[] uno = new byte[1];
        MemoryStream memoria = new MemoryStream();
        int f1 = 0, f2 = 0, f3 = 0, f4 = 0;
        while (memoria.Length < 32768)
        {
            int n = flujo.Read(uno, 0, 1);
            if (n <= 0) return null;
            byte b = uno[0];
            memoria.WriteByte(b);
            f1 = f2; f2 = f3; f3 = f4; f4 = b;
            if (f1 == 13 && f2 == 10 && f3 == 13 && f4 == 10)
            {
                byte[] todo = memoria.ToArray();
                return Encoding.UTF8.GetString(todo, 0, todo.Length - 4);
            }
        }
        return null;
    }

    private static void Responder(Stream flujo, string estado, string extra)
    {
        string texto = "HTTP/1.1 " + estado + "\r\n" + extra + "Content-Length: 0\r\nConnection: close\r\n\r\n";
        byte[] bytes = Encoding.ASCII.GetBytes(texto);
        flujo.Write(bytes, 0, bytes.Length);
        flujo.Flush();
    }

    public string IpPublica()
    {
        lock (_candado)
        {
            if (_ipCache.Length > 0 && (DateTime.UtcNow - _ipCuando).TotalSeconds < 120)
                return _ipCache;
        }
        string ip = "?";
        try
        {
            HttpWebRequest peticion = (HttpWebRequest)WebRequest.Create("http://api.ipify.org");
            peticion.Proxy = null;
            peticion.Timeout = 5000;
            peticion.ReadWriteTimeout = 5000;
            peticion.UserAgent = "AntiGem-Proxy";
            using (HttpWebResponse respuesta = (HttpWebResponse)peticion.GetResponse())
            using (StreamReader lector = new StreamReader(respuesta.GetResponseStream()))
                ip = lector.ReadToEnd().Trim();
        }
        catch { ip = "?"; }
        lock (_candado) { _ipCache = ip; _ipCuando = DateTime.UtcNow; }
        return ip;
    }
}
'@

try {
  Add-Type -TypeDefinition $codigo -Language CSharp -ErrorAction Stop
} catch {
  Write-Host "No se pudo preparar el proxy:" -ForegroundColor Red
  Write-Host $_.Exception.Message -ForegroundColor Red
  exit 1
}

# ---------------------------------------------------------------------------
# Puerto libre
# ---------------------------------------------------------------------------
$ocupado = $false
try {
  $conexiones = Get-NetTCPConnection -LocalPort $Puerto -State Listen -ErrorAction Stop
  if ($conexiones) { $ocupado = $true }
} catch { }
if ($ocupado) {
  Write-Host "El puerto $Puerto ya esta en uso. Prueba otro:" -ForegroundColor Yellow
  Write-Host "  Iniciar-Proxy-VPN.bat -Puerto 8889"
  Write-Host ""
  exit 1
}

# ---------------------------------------------------------------------------
# Firewall de Windows (si se puede, sin pedir permisos)
# ---------------------------------------------------------------------------
$admin = $false
try {
  $identidad = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = New-Object Security.Principal.WindowsPrincipal($identidad)
  $admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch { }

if ($admin) {
  try {
    & netsh advfirewall firewall delete rule name="AntiGem Proxy VPN" 2>$null | Out-Null
    & netsh advfirewall firewall add rule name="AntiGem Proxy VPN" dir=in action=allow protocol=TCP localport=$Puerto profile=private 2>$null | Out-Null
    Write-Host "Firewall: regla creada para el puerto $Puerto (redes privadas)." -ForegroundColor DarkGray
  } catch { }
} else {
  Write-Host "Firewall: si el telefono no conecta, abre PowerShell como administrador y ejecuta:" -ForegroundColor Yellow
  Write-Host "  netsh advfirewall firewall add rule name=`"AntiGem Proxy VPN`" dir=in action=allow protocol=TCP localport=$Puerto profile=private"
}

# ---------------------------------------------------------------------------
# Direcciones de este PC en la red local
# ---------------------------------------------------------------------------
$ips = @()
try {
  $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
    Where-Object {
      $_.IPAddress -notlike "127.*" -and
      $_.IPAddress -notlike "169.254.*" -and
      $_.PrefixOrigin -ne "WellKnown"
    } |
    Select-Object -ExpandProperty IPAddress)
} catch { }
if ($ips.Count -eq 0) {
  try {
    $ips = @([System.Net.Dns]::GetHostAddresses([System.Net.Dns]::GetHostName()) |
      Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } |
      ForEach-Object { $_.IPAddressToString })
  } catch { }
}

$proxy = New-Object AntiGemProxy -ArgumentList ([Console]::Out)
$proxy.Iniciar($Puerto, $Clave)

Set-Content -Path $pidArchivo -Value $PID -Encoding ASCII

Write-Host ""
Write-Host "Proxy activo en el puerto $Puerto." -ForegroundColor Green
if ($ips.Count -gt 0) {
  foreach ($ip in $ips) {
    Write-Host ("  Direccion:  http://{0}:{1}" -f $ip, $Puerto) -ForegroundColor Cyan
  }
} else {
  Write-Host ("  Direccion:  http://IP-DEL-PC:{0}" -f $Puerto) -ForegroundColor Cyan
}
if ($Clave.Length -gt 0) {
  Write-Host "  Clave del proxy: $Clave"
}
Write-Host ""
Write-Host "Salida a Internet de este PC: $($proxy.IpPublica())"
Write-Host "  (debe ser la IP de la VPN; comprueba que PIA esta conectada)"
Write-Host ""
Write-Host "En el telefono, una vez:"
if ($ips.Count -gt 0) {
  Write-Host ("  bash usar-proxy.sh {0} {1}" -f $ips[0], $Puerto) -ForegroundColor Yellow
} else {
  Write-Host ("  bash usar-proxy.sh IP-DEL-PC {0}" -f $Puerto) -ForegroundColor Yellow
}
Write-Host ""
Write-Host "Deja esta ventana abierta mientras uses los modelos."
Write-Host "Para parar: cierra la ventana o ejecuta Detener-Proxy-VPN.bat"
Write-Host ""

try {
  while ($true) { Start-Sleep -Seconds 2 }
} finally {
  $proxy.Parar()
  Remove-Item $pidArchivo -ErrorAction SilentlyContinue
  Write-Host ""
  Write-Host "Proxy detenido."
}
