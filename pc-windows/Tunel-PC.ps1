# AntiGem PC Connector - tunel local
#
# Abre un puerto en 127.0.0.1 dentro del PC y reenvia todo al telefono.
# Hace falta para que Chrome trate la pagina como "local seguro" y permita
# elegir una carpeta real de Windows (File System Access API).
#
# Lo arranca Conectar-PC.ps1; no hace falta ejecutarlo a mano.

param(
    [Parameter(Mandatory = $true)][int]$LocalPort,
    [Parameter(Mandatory = $true)][string]$RemoteHost,
    [Parameter(Mandatory = $true)][int]$RemotePort
)

$ErrorActionPreference = "Stop"

Add-Type -TypeDefinition @'
using System;
using System.Net;
using System.Net.Sockets;
using System.Threading;
using System.Threading.Tasks;

public static class AntiGemRelay
{
    public static void Start(int localPort, string remoteHost, int remotePort)
    {
        TcpListener listener = new TcpListener(IPAddress.Loopback, localPort);
        listener.Start(256);
        while (true)
        {
            TcpClient cliente = listener.AcceptTcpClient();
            Thread hilo = new Thread(delegate() { Atender(cliente, remoteHost, remotePort); });
            hilo.IsBackground = true;
            hilo.Start();
        }
    }

    static void Atender(TcpClient cliente, string host, int puerto)
    {
        try
        {
            cliente.NoDelay = true;
            TcpClient servidor = new TcpClient();
            servidor.Connect(host, puerto);
            servidor.NoDelay = true;
            NetworkStream a = cliente.GetStream();
            NetworkStream b = servidor.GetStream();
            Task t1 = Task.Run(delegate() { Copiar(a, b); });
            Task t2 = Task.Run(delegate() { Copiar(b, a); });
            Task.WaitAny(t1, t2);
            try { cliente.Close(); } catch { }
            try { servidor.Close(); } catch { }
        }
        catch
        {
            try { cliente.Close(); } catch { }
        }
    }

    static void Copiar(NetworkStream desde, NetworkStream hacia)
    {
        byte[] buffer = new byte[32768];
        try
        {
            while (true)
            {
                int leidos = desde.Read(buffer, 0, buffer.Length);
                if (leidos <= 0) break;
                hacia.Write(buffer, 0, leidos);
                hacia.Flush();
            }
        }
        catch { }
    }
}
'@

try {
    [AntiGemRelay]::Start($LocalPort, $RemoteHost, $RemotePort)
} catch {
    exit 1
}
