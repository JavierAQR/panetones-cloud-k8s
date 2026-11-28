# Comprueba que todo este vivo antes de las capturas o la demo y, si se confirma, borra los pedidos de prueba.
#   powershell -ExecutionPolicy Bypass -File scripts\preparar-capturas.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\preparar-capturas.ps1 -SoloVerificar
param([switch]$SoloVerificar)
$NS = 'panetones'
$script:malas = 0
function Write-Prueba([string]$que, [bool]$ok, [string]$detalle, [string]$arreglo = '') {
    if ($ok) { Write-Host ('[ OK ]  {0,-28} {1}' -f $que, $detalle) -ForegroundColor Green }
    else {
        $script:malas++
        Write-Host ('[FALLA] {0,-28} {1}' -f $que, $detalle) -ForegroundColor Red
        if ($arreglo) { Write-Host "         -> $arreglo" -ForegroundColor Yellow }
    }
}
# Devuelve el texto de la respuesta o $null. Se comprueba el contenido para no confundir
# el Grafana de este proyecto con otro que use el mismo puerto.
function Get-Web([string]$url) {
    try { return (Invoke-WebRequest $url -UseBasicParsing -TimeoutSec 5).Content } catch { return $null }
}
Write-Host '== 1. Cluster =='
$ctx = kubectl config current-context
Write-Prueba 'contexto de kubectl' ($ctx -eq 'minikube') "$ctx" 'kubectl config use-context minikube'
$nodo = kubectl get node minikube --no-headers --request-timeout=8s
$ok = ($LASTEXITCODE -eq 0) -and ("$nodo" -match '\sReady\s')
Write-Prueba 'minikube' $ok "$nodo" 'minikube start'
if (-not $ok -or $ctx -ne 'minikube') { Write-Host 'Sin cluster no se puede seguir.' -ForegroundColor Red; exit 1 }
# Ojo: PowerShell no distingue mayusculas; la variable del bucle no puede llamarse $ns.
foreach ($espacio in $NS, 'monitoring', 'ingress-nginx') {
    $pods = ((kubectl get pods -n $espacio -o json) -join "`n" | ConvertFrom-Json).items
    $mal = @($pods | Where-Object { $_.status.phase -ne 'Succeeded' -and @($_.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' }).Count -eq 0 })
    Write-Prueba "Pods de $espacio" ($pods.Count -gt 0 -and $mal.Count -eq 0) "$($pods.Count) Pods, $($mal.Count) sin estar listos" "kubectl get pods -n $espacio"
}
$h = ((kubectl get hpa api-pedidos -n $NS -o json) -join "`n") | ConvertFrom-Json
$cpu = @($h.status.currentMetrics | Where-Object { $_.resource.name -eq 'cpu' })[0].resource.current.averageUtilization
Write-Prueba 'HPA con porcentaje real' ($null -ne $cpu) "cpu=$cpu%/60%" 'Esperar 1-2 min; si sigue: kubectl top pods -n panetones'
Write-Prueba 'HPA en reposo (minimo)' ($h.spec.minReplicas -gt 0 -and $h.status.currentReplicas -eq $h.spec.minReplicas) "replicas=$($h.status.currentReplicas)" 'Esperar unos 5 min a que baje'
$pvc = kubectl get pvc redis-datos -n $NS -o 'jsonpath={.status.phase}'
Write-Prueba 'PVC de Redis' ($pvc -eq 'Bound') "$pvc"

Write-Host '== 2. Tunel y port-forward =='
$t = Get-Web 'http://localhost/'
Write-Prueba 'tienda (minikube tunnel)' ("$t" -match 'Tienda de panetones') 'http://localhost' 'En otra ventana: minikube tunnel'
$t = Get-Web 'http://localhost:3001/api/health'
Write-Prueba 'Grafana (3001)' ("$t" -match '"database"\s*:\s*"ok"') 'http://localhost:3001/d/panetones' 'En otra ventana: kubectl port-forward -n monitoring svc/kps-grafana 3001:80'
$t = Get-Web 'http://localhost:9090/api/v1/rules'
Write-Prueba 'Prometheus (9090)' ("$t" -match 'ApiPedidosCpuAlta') 'http://localhost:9090/alerts (con las alertas del proyecto)' 'En otra ventana: kubectl port-forward -n monitoring svc/kps-prometheus 9090:9090'
$activas = 0
try { $activas = @((Invoke-RestMethod 'http://localhost:9090/api/v1/alerts' -TimeoutSec 5).data.alerts | Where-Object { $_ }).Count } catch { $activas = -1 }
Write-Prueba 'sin alertas activas' ($activas -eq 0) "$activas" 'Esperar a que se resuelvan antes de capturar'
$t = Get-Web 'http://localhost:9093/api/v2/status'
Write-Prueba 'Alertmanager (9093)' ("$t" -match 'versionInfo') 'http://localhost:9093' 'En otra ventana: kubectl port-forward -n monitoring svc/kps-alertmanager 9093:9093'

Write-Host '== 3. Equipo =='
$ram = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB, 1)
Write-Prueba 'RAM libre en Windows' ($ram -ge 2) "$ram GB (minimo recomendado: 2)" 'Cerrar programas'
Write-Prueba 'k6 instalado' ([bool](Get-Command k6 -ErrorAction SilentlyContinue)) '' 'winget install GrafanaLabs.k6'
Write-Prueba 'ningun k6 en marcha' (-not (Get-Process k6 -ErrorAction SilentlyContinue)) '' 'Esperar a que termine la carga anterior'

Write-Host '== 4. Pedidos de prueba en Redis =='
$b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'limpiar_pedidos.py')))
function Invoke-Limpieza([string]$modo) {
    $py = "import base64,sys;sys.argv=['x','$modo'];exec(base64.b64decode('$b64'))"
    kubectl exec -n $NS deploy/api-pedidos -- python -c $py
}
$salida = Invoke-Limpieza 'contar'
if ($LASTEXITCODE -ne 0) { Write-Prueba 'lectura de Redis' $false 'no se pudo leer' }
else {
    $salida | ForEach-Object { Write-Host $_ }
    if ($SoloVerificar) { Write-Host 'Modo -SoloVerificar: no se borra nada.' }
    elseif ("$salida" -match 'de_prueba=0 ') { Write-Host 'No hay pedidos de prueba que borrar.' }
    else {
        Write-Host 'Se borraran SOLO los "de prueba". No se puede deshacer.' -ForegroundColor Yellow
        $r = ''
        try { $r = Read-Host 'Escribe BORRAR para confirmar (cualquier otra cosa cancela)' } catch { $r = '' }
        if ($r -ceq 'BORRAR') { Invoke-Limpieza 'borrar' | ForEach-Object { Write-Host $_ } }
        else { Write-Host 'Cancelado: no se borro nada.' }
    }
}

Write-Host '== 5. Prueba de carga con VUS=12 (6 min; el HPA tarda unos 2 min en subir) =='
$s = (Get-Date).ToString('yyyyMMdd-HHmm')
Write-Host 'Ventana 1 (registrador, primero):'
Write-Host "  powershell -ExecutionPolicy Bypass -File scripts\registrar-hpa.ps1 -Salida evidencias\hpa-timeline-$s.csv"
Write-Host 'Ventana 2 (unos 20 s despues):'
Write-Host "  cmd /c `"k6 run --quiet --no-color -e VUS=12 loadtest\k6-pedidos.js > evidencias\k6-resultado-$s.txt 2>&1`""
Write-Host 'Ventana 3 (para la captura del HPA):'
Write-Host '  kubectl get hpa -n panetones -w'
if ($script:malas -gt 0) { Write-Host "RESULTADO: $($script:malas) comprobaciones con falla." -ForegroundColor Red; exit 1 }
Write-Host 'RESULTADO: todo listo.' -ForegroundColor Green
exit 0
