# Registra el HPA de api-pedidos en CSV mientras corre k6 y hasta que vuelve al minimo.
# Iniciarlo ANTES que k6: las primeras filas son el estado "antes".
#   powershell -ExecutionPolicy Bypass -File scripts\registrar-hpa.ps1
# No sobrescribe: si el CSV ya existe, se detiene (usar -Salida con otro nombre).
param(
    [string]$Salida = (Join-Path $PSScriptRoot '..\evidencias\hpa-timeline.csv'),
    [int]$Intervalo = 5,
    [int]$EsperaK6Seg = 120,
    [int]$MaxBajadaMin = 12
)
$Salida = [IO.Path]::GetFullPath($Salida)
if (Test-Path -LiteralPath $Salida) {
    Write-Error "Ya existe $Salida. Usa -Salida con otro nombre para no perder la evidencia."
    exit 1
}
[IO.File]::WriteAllText($Salida, "hora,cpu_pct,replicas_deseadas,replicas_listas`n")

$inicio = Get-Date
$vistoK6 = $false
$finK6 = $null
$proxima = $inicio
while ($true) {
    $cpu = ''; $deseadas = ''; $listas = ''; $minimo = $null
    $texto = kubectl get hpa/api-pedidos deploy/api-pedidos -n panetones -o json --request-timeout=4s
    if ($LASTEXITCODE -eq 0) {
        $items = (($texto -join "`n") | ConvertFrom-Json).items
        $hpa = $items | Where-Object { $_.kind -eq 'HorizontalPodAutoscaler' }
        $dep = $items | Where-Object { $_.kind -eq 'Deployment' }
        $minimo = $hpa.spec.minReplicas
        $deseadas = $hpa.status.desiredReplicas
        $listas = [int]$dep.status.readyReplicas
        # Vacio = el HPA muestra <unknown>.
        foreach ($m in $hpa.status.currentMetrics) {
            if ($m.type -eq 'Resource' -and $m.resource.name -eq 'cpu') { $cpu = $m.resource.current.averageUtilization }
        }
    }
    $hora = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
    [IO.File]::AppendAllText($Salida, "$hora,$cpu,$deseadas,$listas`n")
    Write-Host "$hora  cpu=$cpu%  deseadas=$deseadas  listas=$listas"

    if (Get-Process -Name k6 -ErrorAction SilentlyContinue) {
        $vistoK6 = $true
        $finK6 = $null
    } elseif ($vistoK6) {
        if ($null -eq $finK6) { $finK6 = Get-Date }
        $seg = ((Get-Date) - $finK6).TotalSeconds
        # Termina cuando vuelve al minimo (con 30 s de margen) o al agotar la espera.
        if ($seg -ge 30 -and $listas -ne '' -and $listas -eq $minimo -and $deseadas -eq $minimo) { break }
        if ($seg -ge $MaxBajadaMin * 60) { Write-Warning 'No volvio al minimo a tiempo.'; break }
    } elseif (((Get-Date) - $inicio).TotalSeconds -ge $EsperaK6Seg) {
        Write-Warning 'k6 no se inicio a tiempo.'
        break
    }
    # Reloj fijo: el tiempo que tarda kubectl no desplaza las muestras.
    $proxima = $proxima.AddSeconds($Intervalo)
    $ms = [int]($proxima - (Get-Date)).TotalMilliseconds
    if ($ms -gt 0) { Start-Sleep -Milliseconds $ms } else { $proxima = Get-Date }
}
Write-Host "CSV guardado en $Salida"
