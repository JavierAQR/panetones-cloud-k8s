# Demostracion completa (unos 8 minutos). Antes: scripts\preparar-capturas.ps1
#   powershell -ExecutionPolicy Bypass -File demo.ps1
# [MANUAL] = lo hace quien expone.  [AUTO] = lo hace el script.  [CAPTURA] = se muestra con evidencias.
# Ensayo sin pausas ni ventanas: -Auto
param([int]$Vus = 12, [switch]$Auto)
Set-Location $PSScriptRoot
$salidas = Join-Path $PSScriptRoot 'demo-salidas'   # ignorada por git: no ensucia /evidencias
New-Item -ItemType Directory -Force $salidas | Out-Null
$marca = (Get-Date).ToString('yyyyMMdd-HHmmss')
$inicio = Get-Date
function Write-Titulo([string]$t) {
    $s = [int]((Get-Date) - $inicio).TotalSeconds
    Write-Host ''
    Write-Host ('==== [{0}:{1:00}] {2} ====' -f [math]::Floor($s / 60), ($s % 60), $t) -ForegroundColor Cyan
}
function Write-Manual([string]$t) { Write-Host "[MANUAL]  $t" -ForegroundColor Yellow }
function Write-Auto([string]$t) { Write-Host "[AUTO]    $t" -ForegroundColor Green }
function Write-Captura([string]$t) { Write-Host "[CAPTURA] $t" -ForegroundColor Magenta }
function Wait-Paso { if ($Auto) { Start-Sleep 3 } else { [void](Read-Host '          Enter para continuar') } }
function Open-Web([string]$u) { if (-not $Auto) { Start-Process $u } }
$estilo = $(if ($Auto) { 'Hidden' } else { 'Normal' })
function Get-AlertaCpu {
    try {
        $r = @((Invoke-RestMethod 'http://localhost:9090/api/v1/rules' -TimeoutSec 4).data.groups | ForEach-Object { $_.rules } | Where-Object { $_.name -eq 'ApiPedidosCpuAlta' })[0]
        return $r.state
    } catch { return 'sin_dato' }
}

try { [void](Invoke-WebRequest 'http://localhost/' -UseBasicParsing -TimeoutSec 5) }
catch { Write-Host 'La tienda no responde en http://localhost. Ejecuta scripts\preparar-capturas.ps1' -ForegroundColor Red; exit 1 }

# ---------------------------------------------------------------- (a) 0:00
Write-Titulo '(a) Estado inicial'
Write-Auto 'Pods, Services, Ingress, HPA y volumen:'
kubectl get pods,svc,ingress,hpa,pvc -n panetones
Write-Manual 'Explicar: 3 servicios + Redis, 2 replicas de api-pedidos, HPA de 2 a 8 al 60%.'
Wait-Paso

# ---------------------------------------------------------------- (b) 0:45
Write-Titulo '(b) Tienda y pedido'
Write-Auto 'Se abre http://localhost'
Open-Web 'http://localhost/'
Write-Manual 'Hacer un pedido, copiar el codigo PAN-... y rastrearlo (RECIBIDO, y avanza cada 30 s).'
if ($Auto) {
    $f = @{ cliente = 'Prueba demo'; direccion = 'Fase 7'; producto_id = 'clasico'; cantidad = '1' }
    $r = Invoke-WebRequest 'http://localhost/comprar' -Method Post -Body $f -UseBasicParsing
    Write-Auto ("Pedido de ensayo: HTTP $($r.StatusCode) " + [regex]::Match($r.Content, 'PAN-[0-9a-f]+-[0-9a-f]+').Value)
}
Wait-Paso

# ---------------------------------------------------------------- (c) 2:00
Write-Titulo "(c) Carga con k6 (VUS=$Vus) y escalado"
Write-Auto 'Se abren dos ventanas: registrador del HPA y k6 (1 min subida, 4.5 min meseta, 15 s bajada).'
Start-Process powershell -WindowStyle $estilo -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'scripts\registrar-hpa.ps1', '-Salida', "demo-salidas\hpa-$marca.csv"
Start-Process cmd -WindowStyle $estilo -ArgumentList '/c', "k6 run --no-color -e VUS=$Vus -e MESETA=4m30s -e BAJADA=15s loadtest\k6-pedidos.js > demo-salidas\k6-$marca.txt 2>&1"
$tK6 = Get-Date
Write-Auto 'Se abren el dashboard de Grafana y las alertas de Prometheus.'
Open-Web 'http://localhost:3001/d/panetones?refresh=5s&from=now-10m&to=now'
Open-Web 'http://localhost:9090/alerts'
Write-Manual 'El HPA tarda unos 2 min. Mientras: iniciar sesion en Grafana (si hace falta) y explicar los paneles.'
Write-Manual 'Frase clave: "es una prueba de estres, muy por encima del pico provisional; demuestra el mecanismo".'
Write-Auto 'Estado cada 5 s hasta que escale y la alerta pase a firing (maximo 3.5 min):'
$subio = $false; $fuego = $false; $max = 2
while (((Get-Date) - $tK6).TotalSeconds -lt 210) {
    $h = ((kubectl get hpa api-pedidos -n panetones -o json) -join "`n") | ConvertFrom-Json
    $d = ((kubectl get deploy api-pedidos -n panetones -o json) -join "`n") | ConvertFrom-Json
    $cpu = @($h.status.currentMetrics | Where-Object { $_.resource.name -eq 'cpu' })[0].resource.current.averageUtilization
    $al = Get-AlertaCpu
    if ($al -eq 'firing') { $fuego = $true }
    $des = [int]$h.status.desiredReplicas; $lis = [int]$d.status.readyReplicas
    if ($lis -gt 2) { $subio = $true; if ($lis -gt $max) { $max = $lis } }
    Write-Host ('          t={0,3}s  cpu={1}%/60%  deseadas={2}  listas={3}  alerta CPU={4}' -f [int]((Get-Date) - $tK6).TotalSeconds, $cpu, $des, $lis, $al)
    if ($subio -and $fuego -and $des -eq $lis) { break }
    Start-Sleep 5
}
if ($subio) { Write-Auto "El HPA escalo: $max replicas listas." } else { Write-Captura 'No escalo a tiempo: mostrar evidencias\hpa-timeline.csv y la captura del HPA.' }

# ---------------------------------------------------------------- (d) ~4:30
Write-Titulo '(d) Alerta y dashboard'
if ($fuego) { Write-Auto 'La alerta ApiPedidosCpuAlta se disparo (firing).' } else { Write-Captura 'No se vio firing: mostrar la captura de la alerta.' }
Open-Web 'http://localhost:9093'
Write-Manual 'Mostrar en Grafana: replicas deseadas/listas, CPU (linea roja = 70%), solicitudes/s, p95 y errores.'
Write-Manual 'Mostrar la alerta en Prometheus y Alertmanager.'
Wait-Paso

# ---------------------------------------------------------------- (e) ~5:30
Write-Titulo '(e) Falla: borrar un Pod de api-pedidos con la carga en marcha'
Write-Auto 'demo-falla.ps1 borra un Pod, mide la recuperacion y cuenta las peticiones fallidas (unos 35 s):'
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\demo-falla.ps1 -Objetivo api -EnVivo -Carpeta $salidas -Nombre "falla-$marca"
Write-Captura 'Serie de referencia: evidencias\falla-api-resumen.csv (5 ejecuciones) y falla-redis-resumen.csv (3).'
Wait-Paso

# ---------------------------------------------------------------- cierre ~7:00
Write-Titulo 'Cierre: bajada de replicas'
kubectl get hpa,pods -n panetones
Write-Captura 'La bajada a 2 tarda unos 5 min tras la carga: NO se espera en vivo. Mostrar evidencias\hpa-timeline.csv.'
Write-Manual 'Limitaciones: un solo nodo, borrado ordenado, muestra pequena, supuestos provisionales.'
$s = [int]((Get-Date) - $inicio).TotalSeconds
Write-Host ('Duracion: {0}:{1:00}. Salidas de esta demo en demo-salidas\ (marca {2}).' -f [math]::Floor($s / 60), ($s % 60), $marca)
