# Demostracion de falla y recuperacion (PowerShell 5.1). Requiere `minikube tunnel` abierto.
#   powershell -ExecutionPolicy Bypass -File scripts\demo-falla.ps1 -Objetivo api
#   powershell -ExecutionPolicy Bypass -File scripts\demo-falla.ps1 -Objetivo redis -Repeticiones 3
#   powershell -ExecutionPolicy Bypass -File scripts\demo-falla.ps1 -Objetivo alerta   (requiere port-forward de 9090 y 9093)
# Solo borra Pods de api-pedidos o redis en el namespace panetones; no cambia HPA, alertas ni nodos.
# Guarda <Nombre>-log.txt, <Nombre>-resumen.csv y <Nombre>-trafico.csv, y se detiene si ya existen.
param(
    [ValidateSet('api', 'redis', 'alerta')][string]$Objetivo = 'api',
    [int]$Repeticiones = 1,
    [string]$Nombre = '',
    [string]$Carpeta = (Join-Path $PSScriptRoot '..\evidencias'),
    [string]$Url = 'http://localhost',
    # Para la demo: no espera a que el HPA vuelva al minimo, solo a que las replicas deseadas esten listas.
    [switch]$EnVivo
)
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
Add-Type -AssemblyName System.Net.Http
[Net.ServicePointManager]::DefaultConnectionLimit = 50
[Net.ServicePointManager]::Expect100Continue = $false
$NS = 'panetones'
if ($Nombre -eq '') { $Nombre = "falla-$Objetivo-" + (Get-Date).ToString('yyyyMMdd-HHmmss') }
$Carpeta = [IO.Path]::GetFullPath($Carpeta)
$fLog = Join-Path $Carpeta "$Nombre-log.txt"
$fRes = Join-Path $Carpeta "$Nombre-resumen.csv"
$fTra = Join-Path $Carpeta "$Nombre-trafico.csv"
foreach ($f in $fLog, $fRes, $fTra) { if (Test-Path -LiteralPath $f) { Write-Error "Ya existe $f. Usa -Nombre con otro valor."; exit 1 } }
if ((kubectl config current-context) -ne 'minikube') { Write-Error 'El contexto de kubectl no es minikube.'; exit 1 }

# Hora de Lima, con independencia de la zona horaria del equipo (UTC-5 todo el ano).
$lima = [TimeZoneInfo]::FindSystemTimeZoneById('SA Pacific Standard Time')
function Get-Lima { [TimeZoneInfo]::ConvertTime([DateTimeOffset]::Now, $lima) }
function Format-Hora($t) { $t.ToString('yyyy-MM-ddTHH:mm:ss.fffzzz') }
function Write-Paso([string]$texto) {
    $l = (Get-Lima).ToString('HH:mm:ss.fff') + '  ' + $texto
    Write-Host $l
    [IO.File]::AppendAllText($fLog, "$l`r`n")
}
function Get-Pods([string]$app) {
    $t = kubectl get pods -n $NS -l "app=$app" -o json --request-timeout=5s
    if ($LASTEXITCODE -ne 0) { return }
    foreach ($p in (($t -join "`n") | ConvertFrom-Json).items) {
        $listo = @($p.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' }).Count -gt 0
        [pscustomobject]@{ Nombre = $p.metadata.name; Listo = $listo; Borrando = [bool]$p.metadata.deletionTimestamp; Creado = [string]$p.metadata.creationTimestamp }
    }
}
function Get-Hpa { ((kubectl get hpa api-pedidos -n $NS -o json --request-timeout=5s) -join "`n") | ConvertFrom-Json }
function Show-Estado {
    $h = Get-Hpa
    $cpu = @($h.status.currentMetrics | Where-Object { $_.resource.name -eq 'cpu' })[0].resource.current.averageUtilization
    Write-Paso "    HPA api-pedidos: cpu=$cpu%/60% deseadas=$($h.status.desiredReplicas) actuales=$($h.status.currentReplicas)"
    foreach ($l in (kubectl get pods -n $NS --no-headers)) { Write-Paso "    $l" }
}
# Estable = Pods listos iguales a los deseados y al minimo del HPA, y ninguno borrandose, 20 s seguidos.
function Wait-Estable {
    $bien = 0; $ini = Get-Date
    while (((Get-Date) - $ini).TotalMinutes -lt 12) {
        $h = Get-Hpa; $a = @(Get-Pods 'api-pedidos'); $r = @(Get-Pods 'redis')
        $meta = $(if ($EnVivo) { $h.status.desiredReplicas } else { $h.spec.minReplicas })
        if ($a.Count -eq $meta -and $h.status.desiredReplicas -eq $meta -and
            @($a | Where-Object { $_.Listo -and -not $_.Borrando }).Count -eq $a.Count -and
            $r.Count -eq 1 -and $r[0].Listo -and -not $r[0].Borrando) { $bien++ } else { $bien = 0 }
        if ($bien -ge $(if ($EnVivo) { 2 } else { 10 })) { return $true }
        Start-Sleep 2
    }
    return $false
}
$cuerpo = '{"cliente":"Prueba falla","direccion":"Fase 6","items":[{"producto_id":"clasico","cantidad":1}]}'
$cliente = New-Object System.Net.Http.HttpClient
$cliente.Timeout = [TimeSpan]::FromSeconds(10)
function Send-Pedido {
    try {
        $c = New-Object System.Net.Http.StringContent($cuerpo, [Text.Encoding]::UTF8, 'application/json')
        $r = $cliente.PostAsync("$Url/pedidos", $c).Result
        if ([int]$r.StatusCode -ne 201) { return $null }
        return ($r.Content.ReadAsStringAsync().Result | ConvertFrom-Json).id
    } catch { return $null }
}
function Read-Pedido([string]$id) { try { return [int]$cliente.GetAsync("$Url/pedidos/$id").Result.StatusCode } catch { return 0 } }

# Trafico: un hilo lee un pedido fijo (cada ~50 ms) y otro escribe (cada ~500 ms, cerca del 25% del request por Pod con 2 replicas).
$codTrafico = {
    param($ctl, $tipo, $url, $id, $cuerpo, $pausa)
    Add-Type -AssemblyName System.Net.Http
    $cl = New-Object System.Net.Http.HttpClient
    $cl.Timeout = [TimeSpan]::FromSeconds(10)
    while (-not $ctl.Fin) {
        $ini = [DateTimeOffset]::Now; $st = 0; $nuevo = ''
        try {
            if ($tipo -eq 'lectura') { $r = $cl.GetAsync("$url/pedidos/$id").Result }
            else { $r = $cl.PostAsync("$url/pedidos", (New-Object System.Net.Http.StringContent($cuerpo, [Text.Encoding]::UTF8, 'application/json'))).Result }
            $st = [int]$r.StatusCode
            $txt = $r.Content.ReadAsStringAsync().Result
            if ($tipo -eq 'escritura' -and $st -eq 201) { $nuevo = ($txt | ConvertFrom-Json).id }
        } catch { $st = 0 }
        $fin = [DateTimeOffset]::Now
        [void]$ctl.Datos.Add([pscustomobject]@{ Ini = $ini; Fin = $fin; Tipo = $tipo; Estado = $st; Id = $nuevo })
        Start-Sleep -Milliseconds $pausa
    }
}
function Start-Trafico([string]$id) {
    $ctl = [hashtable]::Synchronized(@{ Fin = $false; Datos = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)); Hilos = @() })
    foreach ($x in @('lectura', 50), @('escritura', 500)) {
        $ps = [PowerShell]::Create()
        [void]$ps.AddScript($codTrafico).AddArgument($ctl).AddArgument($x[0]).AddArgument($Url).AddArgument($id).AddArgument($cuerpo).AddArgument($x[1])
        $ctl.Hilos += , @($ps, $ps.BeginInvoke())
    }
    return $ctl
}
function Stop-Trafico($ctl) {
    $ctl.Fin = $true
    foreach ($h in $ctl.Hilos) { try { [void]$h[0].EndInvoke($h[1]) } catch { Write-Warning "$_" }; $h[0].Dispose() }
}
function Test-Ok($d) { ($d.Tipo -eq 'lectura' -and $d.Estado -eq 200) -or ($d.Tipo -eq 'escritura' -and $d.Estado -eq 201) }
function Measure-Trafico($ctl, $t0, [int]$n) {
    $todo = @($ctl.Datos.ToArray())
    $sb = New-Object Text.StringBuilder
    foreach ($d in ($todo | Sort-Object Ini)) {
        [void]$sb.Append(('{0},{1},{2:F3},{3},{4},{5:F0}' -f $n, (Format-Hora ([TimeZoneInfo]::ConvertTime($d.Ini, $lima))), ($d.Ini - $t0).TotalSeconds, $d.Tipo, $d.Estado, ($d.Fin - $d.Ini).TotalMilliseconds) + "`n")
    }
    [IO.File]::AppendAllText($fTra, $sb.ToString())
    # Solo cuenta lo que termino despues de la orden de borrado.
    $v = @($todo | Where-Object { $_.Fin -ge $t0 })
    $mal = @($v | Where-Object { -not (Test-Ok $_) } | Sort-Object Ini)
    $porCodigo = (($mal | Group-Object Estado | ForEach-Object { "$($_.Name)x$($_.Count)" }) -join ' ')
    $corte = 0.0; $primero = ''; $vuelve = ''
    if ($mal.Count -gt 0) {
        $iniMal = $mal[0].Ini
        $ultMal = ($mal | Sort-Object Fin)[-1].Fin
        # El corte termina con la primera respuesta correcta posterior a la ultima fallida.
        $ok = @($v | Where-Object { (Test-Ok $_) -and $_.Fin -gt $ultMal } | Sort-Object Fin)
        $finCorte = $(if ($ok.Count -gt 0) { $ok[0].Fin } else { $ultMal })
        $corte = ($finCorte - $iniMal).TotalSeconds
        $primero = '{0:F2}' -f ($iniMal - $t0).TotalSeconds
        $vuelve = '{0:F2}' -f ($finCorte - $t0).TotalSeconds
    }
    # Pedidos confirmados con 201 antes y durante la falla: todos deben poder leerse al final.
    $ids = @($todo | Where-Object { $_.Id -ne '' } | ForEach-Object { $_.Id })
    $perdidos = @($ids | Where-Object { (Read-Pedido $_) -ne 200 })
    [pscustomobject]@{
        Total = $v.Count
        LecOk = @($v | Where-Object { $_.Tipo -eq 'lectura' -and $_.Estado -eq 200 }).Count
        EscOk = @($v | Where-Object { $_.Tipo -eq 'escritura' -and $_.Estado -eq 201 }).Count
        Fallos = $mal.Count; Codigos = $porCodigo; Corte = $corte; Primero = $primero; Vuelve = $vuelve
        Confirmados = $ids.Count; Perdidos = $perdidos.Count
    }
}

[IO.File]::WriteAllText($fTra, "ejecucion,hora_lima,seg_desde_borrado,tipo,codigo_http,ms`n")
Write-Paso "=== PRUEBA $Nombre  objetivo=$Objetivo  repeticiones=$Repeticiones  $(Format-Hora (Get-Lima)) (hora de Lima) ==="

if ($Objetivo -ne 'alerta') {
    [IO.File]::WriteAllText($fRes, "ejecucion,hora_lima,pod_borrado,pod_nuevo,replicas_deseadas,recuperacion_s,peticiones,lecturas_200,escrituras_201,fallidas,codigos_fallidos,corte_s,primer_fallo_s,vuelve_s,pedido_previo_http,pedidos_confirmados,pedidos_perdidos`n")
    $app = $(if ($Objetivo -eq 'api') { 'api-pedidos' } else { 'redis' })
    $tiempos = @(); $cortes = @(); $vueltas = @(); $sumFallos = 0; $sumPet = 0; $sumPerd = 0
    for ($n = 1; $n -le $Repeticiones; $n++) {
        Write-Paso "--- Ejecucion $n de $Repeticiones ---"
        Write-Paso 'Esperando un estado estable...'
        if (-not (Wait-Estable)) { Write-Paso 'ABORTADO: no se estabilizo en 12 minutos.'; exit 1 }
        Write-Paso '(a) Estado inicial'
        Show-Estado
        $previo = Send-Pedido
        if ($null -eq $previo) { Write-Paso "ABORTADO: no se pudo crear un pedido en $Url (tunel abierto?)"; exit 1 }
        Write-Paso "    Pedido creado antes de la falla: $previo"
        Write-Paso '(b) Trafico continuo de lectura y escritura (5 s antes de la falla)'
        $ctl = Start-Trafico $previo
        Start-Sleep 5
        $antes = @(Get-Pods $app)
        $deseadas = $(if ($Objetivo -eq 'api') { [int](Get-Hpa).status.desiredReplicas } else { 1 })
        if ($EnVivo -and $Objetivo -eq 'api') {
            # Si el HPA sigue escalando, espera a que todas las replicas deseadas esten listas.
            $lim = Get-Date
            while (((Get-Date) - $lim).TotalSeconds -lt 60) {
                $deseadas = [int](Get-Hpa).status.desiredReplicas
                $antes = @(Get-Pods $app | Where-Object { -not $_.Borrando })
                if ($antes.Count -eq $deseadas -and @($antes | Where-Object { $_.Listo }).Count -eq $deseadas) { break }
                Start-Sleep 1
            }
        }
        # Solo se borra un Pod listo y, entre ellos, el mas antiguo: el que de verdad atiende trafico.
        $listos = @($antes | Where-Object { $_.Listo -and -not $_.Borrando } | Sort-Object Creado)
        if ($listos.Count -lt $deseadas) { Write-Paso 'ABORTADO: no estan listas todas las replicas deseadas.'; Stop-Trafico $ctl; exit 1 }
        $victima = $listos[0].Nombre
        Write-Paso "(c) Borrando el Pod $victima"
        $t0 = Get-Lima
        kubectl delete pod $victima -n $NS --wait=false | Out-Null
        $rec = -1.0; $nuevo = ''
        while (((Get-Lima) - $t0).TotalSeconds -lt 120) {
            $vivos = @(Get-Pods $app | Where-Object { $_.Nombre -ne $victima -and -not $_.Borrando -and $_.Listo })
            $sonNuevos = @($vivos | Where-Object { @($antes | ForEach-Object { $_.Nombre }) -notcontains $_.Nombre })
            if ($vivos.Count -ge $deseadas -and $sonNuevos.Count -gt 0) {
                $rec = ((Get-Lima) - $t0).TotalSeconds; $nuevo = $sonNuevos[0].Nombre; break
            }
            Start-Sleep -Milliseconds 100
        }
        if ($rec -lt 0) { Write-Paso '(d) NO se recupero en 120 s' } else { Write-Paso ('(d) {0}/{0} replicas Ready en {1:F2} s (Pod nuevo: {2})' -f $deseadas, $rec, $nuevo) }
        # Sigue midiendo hasta que el Pod viejo desaparece y 8 s mas, por si fallan peticiones al apagarse.
        $lim = Get-Date
        while (@(Get-Pods $app | Where-Object { $_.Nombre -eq $victima }).Count -gt 0 -and ((Get-Date) - $lim).TotalSeconds -lt 60) { Start-Sleep -Milliseconds 500 }
        Start-Sleep 8
        Stop-Trafico $ctl
        $m = Measure-Trafico $ctl $t0 $n
        Write-Paso ('(e) Peticiones desde el borrado: {0}  |  lecturas 200: {1}  |  escrituras 201: {2}  |  fallidas: {3} {4}' -f $m.Total, $m.LecOk, $m.EscOk, $m.Fallos, $m.Codigos)
        if ($m.Fallos -gt 0) { Write-Paso ('    Corte: {0:F2} s (primer fallo a los {1} s, servicio de vuelta a los {2} s)' -f $m.Corte, $m.Primero, $m.Vuelve) }
        $cod = Read-Pedido $previo
        Write-Paso "(f) Pedido previo a la falla: HTTP $cod  |  pedidos confirmados en la prueba: $($m.Confirmados), perdidos: $($m.Perdidos)"
        [IO.File]::AppendAllText($fRes, ('{0},{1},{2},{3},{4},{5:F2},{6},{7},{8},{9},{10},{11:F2},{12},{13},{14},{15},{16}' -f $n, (Format-Hora $t0), $victima, $nuevo, $deseadas, $rec, $m.Total, $m.LecOk, $m.EscOk, $m.Fallos, $m.Codigos, $m.Corte, $m.Primero, $m.Vuelve, $cod, $m.Confirmados, $m.Perdidos) + "`n")
        $tiempos += $rec; $cortes += $m.Corte; $sumFallos += $m.Fallos; $sumPet += $m.Total; $sumPerd += $m.Perdidos
        if ($m.Vuelve -ne '') { $vueltas += [double]$m.Vuelve }
    }
    Write-Paso '=== RESUMEN ==='
    $r = $tiempos | Measure-Object -Minimum -Average -Maximum
    Write-Paso ('Recuperacion del Pod (s): min {0:F2}  prom {1:F2}  max {2:F2}' -f $r.Minimum, $r.Average, $r.Maximum)
    $c = $cortes | Measure-Object -Minimum -Average -Maximum
    Write-Paso ('Duracion del corte (s):   min {0:F2}  prom {1:F2}  max {2:F2}' -f $c.Minimum, $c.Average, $c.Maximum)
    if ($vueltas.Count -gt 0) {
        $w = $vueltas | Measure-Object -Minimum -Average -Maximum
        Write-Paso ('Servicio de vuelta tras el borrado (s): min {0:F2}  prom {1:F2}  max {2:F2}' -f $w.Minimum, $w.Average, $w.Maximum)
    }
    Write-Paso "Peticiones: $sumPet  fallidas: $sumFallos  pedidos perdidos: $sumPerd"
} else {
    # Mantiene menos de 2 replicas sin cambiar configuracion: protege un Pod (nunca se borra)
    # y borra cada reemplazo antes de que quede listo. Si el script se corta, el ReplicaSet se recupera solo.
    function Get-EstadoAlerta {
        try {
            $g = (Invoke-RestMethod 'http://localhost:9090/api/v1/rules' -TimeoutSec 5).data.groups
            $regla = @($g | ForEach-Object { $_.rules } | Where-Object { $_.name -eq 'ApiPedidosPocasReplicas' })[0]
            $otra = @($g | ForEach-Object { $_.rules } | Where-Object { $_.name -ne 'ApiPedidosPocasReplicas' } | ForEach-Object { "$($_.name)=$($_.state)" }) -join ' '
            # Invoke-RestMethod 5.1 entrega el arreglo JSON como un solo objeto: hay que recorrerlo.
            $lista = Invoke-RestMethod 'http://localhost:9093/api/v2/alerts' -TimeoutSec 5
            $am = @($lista | ForEach-Object { $_ } | Where-Object { $_.labels.alertname -eq 'ApiPedidosPocasReplicas' }).Count
            [pscustomobject]@{ Estado = $regla.state; Alertmanager = $am; Otras = $otra; Alertas = $regla.alerts }
        } catch { [pscustomobject]@{ Estado = 'sin_dato'; Alertmanager = ''; Otras = ''; Alertas = @() } }
    }
    [IO.File]::WriteAllText($fRes, "hora_lima,seg,estado_alerta,en_alertmanager,replicas_disponibles,otras_alertas`n")
    if (-not (Wait-Estable)) { Write-Paso 'ABORTADO: no se estabilizo.'; exit 1 }
    Write-Paso 'Estado inicial'; Show-Estado
    $previo = Send-Pedido
    if ($null -eq $previo) { Write-Paso 'ABORTADO: no se pudo crear un pedido.'; exit 1 }
    $e = Get-EstadoAlerta
    if ($e.Estado -ne 'inactive') { Write-Paso "ABORTADO: la alerta no parte de inactive ($($e.Estado))."; exit 1 }
    $protegido = @(Get-Pods 'api-pedidos')[0].Nombre
    Write-Paso "Pod protegido, no se borra y sigue atendiendo: $protegido"
    $ctl = Start-Trafico $previo
    Start-Sleep 5
    $t0 = Get-Lima; $borrados = 0; $ult = ''; $fase = 'mantener'; $tFire = $null; $proxEstado = $t0; $escape = $false
    while (((Get-Lima) - $t0).TotalSeconds -lt 360) {
        $s = ((Get-Lima) - $t0).TotalSeconds
        $pods = @(Get-Pods 'api-pedidos')
        if ($fase -eq 'mantener' -and $pods.Count -gt 0) {
            # Salvaguarda: si el Pod protegido no esta listo, no se borra nada mas.
            if (@($pods | Where-Object { $_.Nombre -eq $protegido -and $_.Listo -and -not $_.Borrando }).Count -eq 0) {
                Write-Paso 'SALVAGUARDA: el Pod protegido no esta listo; se deja de borrar.'; $fase = 'recuperar'
            } else {
                foreach ($p in @($pods | Where-Object { $_.Nombre -ne $protegido -and -not $_.Borrando })) {
                    if ($p.Listo -and $borrados -gt 0) { $escape = $true }
                    kubectl delete pod $p.Nombre -n $NS --wait=false | Out-Null
                    $borrados++
                }
            }
        }
        if ((Get-Lima) -ge $proxEstado) {
            $proxEstado = (Get-Lima).AddSeconds(3)
            $e = Get-EstadoAlerta
            $disp = kubectl get deploy api-pedidos -n $NS -o jsonpath='{.status.availableReplicas}'
            [IO.File]::AppendAllText($fRes, ('{0},{1:F1},{2},{3},{4},{5}' -f (Format-Hora (Get-Lima)), $s, $e.Estado, $e.Alertmanager, $disp, $e.Otras) + "`n")
            $clave = "$($e.Estado) alertmanager=$($e.Alertmanager) otras: $($e.Otras)"
            if ($clave -ne $ult) { Write-Paso ('t={0,5:F1}s  disponibles={1}  alerta={2}' -f $s, $disp, $clave); $ult = $clave }
            if ($fase -eq 'mantener' -and $e.Estado -eq 'firing' -and $e.Alertmanager -gt 0) {
                $tFire = Get-Lima; $fase = 'recuperar'
                Write-Paso ('FIRING en Prometheus y Alertmanager a los {0:F1} s. {1}' -f $s, @($e.Alertas)[0].labels.severity)
                Write-Paso 'Se deja de borrar: el ReplicaSet debe recuperar solo.'
            }
            if ($fase -eq 'mantener' -and $s -gt 180) { Write-Paso 'No se disparo en 180 s; se detiene.'; $fase = 'recuperar' }
            if ($fase -eq 'recuperar' -and $e.Estado -eq 'inactive' -and $e.Alertmanager -eq 0 -and [int]$disp -ge 2) { break }
        }
        # Bucle rapido mientras se mantiene la condicion: el reemplazo tarda varios segundos en estar listo.
        Start-Sleep -Milliseconds $(if ($fase -eq 'mantener') { 700 } else { 1000 })
    }
    Write-Paso ('Alerta={0} a los {1:F1} s. Pods borrados en total: {2}. Algun reemplazo llego a Ready: {3}' -f $e.Estado, ((Get-Lima) - $t0).TotalSeconds, $borrados, $escape)
    Start-Sleep 8
    Stop-Trafico $ctl
    $m = Measure-Trafico $ctl $t0 1
    Write-Paso ('Peticiones: {0}  lecturas 200: {1}  escrituras 201: {2}  fallidas: {3} {4}' -f $m.Total, $m.LecOk, $m.EscOk, $m.Fallos, $m.Codigos)
    Write-Paso "Pedido previo: HTTP $(Read-Pedido $previo)  |  confirmados: $($m.Confirmados), perdidos: $($m.Perdidos)"
    Write-Paso 'Estado final'; Show-Estado
}
$cliente.Dispose()
Write-Paso "Fin $(Format-Hora (Get-Lima)). Archivos: $Nombre-log.txt, $Nombre-resumen.csv, $Nombre-trafico.csv"
