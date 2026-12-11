# =============================================================================
#  Control manual de los Rollouts — Autor: Jhonatan Tipan
#  Hace lo mismo que el plugin "kubectl argo rollouts" (promote, abort, set image,
#  get rollout), usando solo kubectl.
#
#  Uso (desde la raíz del repo):
#    ...\control.ps1 -Rollout app-canary -Accion estado
#    ...\control.ps1 -Rollout app-canary -Accion version -Imagen yellow   # v2
#    ...\control.ps1 -Rollout app-canary -Accion promover                 # promoción manual
#    ...\control.ps1 -Rollout app-canary -Accion abortar                  # rollback inmediato
#    ...\control.ps1 -Rollout app-canary -Accion trafico                  # 40 peticiones: % por versión
#  Rollout: app-canary | app-bluegreen     Imagen: blue (v1) | yellow (v2) | bad-red (v3 con fallas)
# =============================================================================
param(
    [Parameter(Mandatory)] [ValidateSet('app-canary', 'app-bluegreen')] [string]$Rollout,
    [Parameter(Mandatory)] [ValidateSet('estado', 'version', 'promover', 'abortar', 'trafico')] [string]$Accion,
    [ValidateSet('blue', 'yellow', 'bad-red')] [string]$Imagen,
    [ValidateSet('active', 'preview')] [string]$Servicio = 'active'
)

$ErrorActionPreference = 'Continue'
$Ctx = 'kind-rollouts-lab'
$NS  = 'rollouts-demo'
$Version = @{ 'blue' = 'v1'; 'yellow' = 'v2'; 'bad-red' = 'v3 (con fallas)' }

function Invoke-K { & kubectl --context $Ctx -n $NS @args }
function Send-Patch($tipo, $json, [switch]$Status) {
    $f = Join-Path $env:TEMP "rollout-patch-$([guid]::NewGuid().ToString('N')).json"
    $json | Set-Content -Encoding ascii $f
    if ($Status) { Invoke-K patch rollout $Rollout --subresource=status --type $tipo --patch-file $f | Out-Null }
    else { Invoke-K patch rollout $Rollout --type $tipo --patch-file $f | Out-Null }
    Remove-Item $f -ErrorAction SilentlyContinue
}

function Show-Estado {
    $r = Invoke-K get rollout $Rollout -o json | ConvertFrom-Json
    $img = $r.spec.template.spec.containers[0].image
    $pasos = @($r.spec.strategy.canary.steps).Count
    Write-Host ''
    Write-Host "Rollout:      $Rollout" -ForegroundColor Cyan
    Write-Host "Estado:       $($r.status.phase)  $($r.status.message)"
    Write-Host "Imagen nueva: $img"
    if ($r.spec.strategy.canary) {
        $w = 0
        $idx = [int]$r.status.currentStepIndex
        for ($i = 0; $i -lt [math]::Min($idx + 1, $pasos); $i++) { if ($r.spec.strategy.canary.steps[$i].setWeight) { $w = $r.spec.strategy.canary.steps[$i].setWeight } }
        if ($r.status.phase -eq 'Healthy') { $w = 100 }
        Write-Host "Paso:         $idx de $pasos   (peso de la versión nueva: $w %)"
    } else {
        Write-Host "Active:       $($r.status.blueGreen.activeSelector)"
        Write-Host "Preview:      $($r.status.blueGreen.previewSelector)"
    }
    if ($r.status.pauseConditions) { Write-Host "Pausa:        $(($r.status.pauseConditions | ForEach-Object { $_.reason }) -join ', ')  -> esperando promoción" -ForegroundColor Yellow }
    if ($r.status.abort) { Write-Host 'Abortado:     sí (rollback a la versión estable)' -ForegroundColor Red }
    Write-Host ''
    Invoke-K get rs -l app=$Rollout -o custom-columns='REPLICASET:.metadata.name,IMAGEN:.spec.template.spec.containers[0].image,DESEADOS:.spec.replicas,LISTOS:.status.readyReplicas'
    Write-Host ''
    Invoke-K get pods -l app=$Rollout -o custom-columns='POD:.metadata.name,IMAGEN:.spec.containers[0].image,ESTADO:.status.phase'
}

function Show-Trafico {
    $puerto = if ($Rollout -eq 'app-canary') { 8097 } elseif ($Servicio -eq 'preview') { 8099 } else { 8098 }
    $conteo = @{}
    1..40 | ForEach-Object {
        try {
            $c = (Invoke-WebRequest "http://localhost:$puerto/color" -UseBasicParsing -DisableKeepAlive -TimeoutSec 5).Content.Trim('"', ' ', "`n")
        } catch { $c = 'ERROR' }
        $conteo[$c] = 1 + [int]$conteo[$c]
    }
    Write-Host ''
    Write-Host "40 peticiones a http://localhost:$puerto/color" -ForegroundColor Cyan
    $conteo.GetEnumerator() | Sort-Object Name | ForEach-Object {
        $pct = [math]::Round($_.Value * 100 / 40)
        Write-Host ("  {0,-8} {1,3} peticiones  {2,3} %  {3}" -f $_.Name, $_.Value, $pct, ('#' * [math]::Round($pct / 2)))
    }
}

switch ($Accion) {
    'estado'   { Show-Estado }
    'trafico'  { Show-Trafico }
    'version'  {
        if (-not $Imagen) { Write-Host 'Falta -Imagen (blue, yellow o bad-red)' -ForegroundColor Red; exit 1 }
        Send-Patch 'json' "[{`"op`":`"replace`",`"path`":`"/spec/template/spec/containers/0/image`",`"value`":`"argoproj/rollouts-demo:$Imagen`"}]"
        Write-Host "Nueva versión: argoproj/rollouts-demo:$Imagen ($($Version[$Imagen]))" -ForegroundColor Green
    }
    'promover' {
        Send-Patch 'merge' '{"spec":{"paused":false}}'
        Send-Patch 'merge' '{"status":{"pauseConditions":null}}' -Status
        Write-Host "Promovido: $Rollout avanza a la siguiente etapa" -ForegroundColor Green
    }
    'abortar'  {
        Send-Patch 'merge' '{"status":{"abort":true}}' -Status
        Write-Host "Abortado: $Rollout vuelve todo el tráfico a la versión estable" -ForegroundColor Red
    }
}
