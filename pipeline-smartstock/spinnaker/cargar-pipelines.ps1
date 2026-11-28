# =============================================================================
#  Crea la aplicación "smartstock" y sus pipelines en Spinnaker usando la API
#  de Gate (http://localhost:8084). Pipelines como código: los JSON de
#  pipelines\ se pueden versionar, revisar en un PR y volver a cargar.
#
#  Uso: powershell -ExecutionPolicy Bypass -File pipeline-smartstock\spinnaker\cargar-pipelines.ps1
# =============================================================================
param([string]$Gate = 'http://localhost:8084')

$ErrorActionPreference = 'Stop'
$Dir = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'pipelines'

function Send-Json($ruta, $archivo) {
    $bytes = [IO.File]::ReadAllBytes((Join-Path $Dir $archivo))   # bytes: conserva tildes y ¿
    Invoke-RestMethod -Method Post -Uri "$Gate$ruta" -ContentType 'application/json; charset=utf-8' -Body $bytes
}

Write-Host "==> Esperando a Gate ($Gate)..." -ForegroundColor Cyan
$ok = $false
for ($i = 0; $i -lt 60; $i++) {
    try { if ((Invoke-RestMethod "$Gate/health" -TimeoutSec 5).status -eq 'UP') { $ok = $true; break } } catch {}
    Start-Sleep -Seconds 5
}
if (-not $ok) { Write-Host 'Gate no responde. Revisa: kubectl --context kind-spinnaker -n spinnaker get pods' -ForegroundColor Red; exit 1 }

Write-Host '==> Aplicación smartstock' -ForegroundColor Cyan
$existe = $false
try { Invoke-RestMethod "$Gate/applications/smartstock" | Out-Null; $existe = $true } catch {}
if (-not $existe) {
    Send-Json '/applications/smartstock/tasks' 'aplicacion.json' | Out-Null
    for ($i = 0; $i -lt 30 -and -not $existe; $i++) {
        Start-Sleep -Seconds 3
        try { Invoke-RestMethod "$Gate/applications/smartstock" | Out-Null; $existe = $true } catch {}
    }
    if (-not $existe) { Write-Host 'No se pudo crear la aplicación' -ForegroundColor Red; exit 1 }
}
Write-Host '    OK  aplicación lista' -ForegroundColor Green

Write-Host '==> Pipelines' -ForegroundColor Cyan
foreach ($p in 'entrega-continua.json', 'rollback-produccion.json') {
    Send-Json '/pipelines' $p | Out-Null
    Write-Host "    OK  $p" -ForegroundColor Green
}
Write-Host "`nAbrir: http://localhost:9900/#/applications/smartstock/executions"
