# =============================================================================
#  Demostración del taller de Argo Rollouts — Autor: Jhonatan Tipan
#
#  CANARY     1. Estado inicial v1 (azul)
#             2. Nueva versión v2 (amarilla) -> 20 % y pausa
#             3. Promoción manual -> 40 % (pausa de 60 s)
#             4. Avanza solo a 60 % y 80 % (pausa manual)
#             5. Promoción manual final -> 100 % v2
#             6. Problema: v3 con fallas al 20 %
#             7. Rollback (abort): todo el tráfico vuelve a v2
#  BLUE-GREEN 8. v2 en "preview" mientras los usuarios siguen en v1
#             9. Promoción manual: "active" pasa a v2
#            10. Rollback: v3 con fallas en preview -> abort
#
#  Se detiene en cada paso para tomar la captura (Enter para seguir).
#  Requisito: haber ejecutado argo-rollouts\instalar.ps1
#  Uso: powershell -ExecutionPolicy Bypass -File argo-rollouts\demo.ps1 [-SinPausa]
# =============================================================================
param([switch]$SinPausa)

$ErrorActionPreference = 'Continue'
$Aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ctl  = Join-Path $Aqui 'control.ps1'
$Ctx  = 'kind-rollouts-lab'
$NS   = 'rollouts-demo'
$script:paso = 0

function Write-Titulo($t) {
    $script:paso++
    Write-Host ''; Write-Host ('=' * 78) -ForegroundColor DarkCyan
    Write-Host (" PASO {0}. {1}" -f $script:paso, $t) -ForegroundColor Cyan
    Write-Host ('=' * 78) -ForegroundColor DarkCyan
}
function Write-Nota($t) { Write-Host "  $t" -ForegroundColor Gray }
function Write-Cmd($t)  { Write-Host ''; Write-Host "PS> $t" -ForegroundColor Yellow }
function Invoke-Ctl {
    Write-Cmd ("control.ps1 " + ($args -join ' '))
    & $Ctl @args
}
function Wait-Captura($n) {
    Write-Host ''; Write-Host "  [Captura $n]" -ForegroundColor Magenta
    if ($env:DEMO_HOOK) { & powershell -ExecutionPolicy Bypass -File $env:DEMO_HOOK $n | Out-Null }
    if (-not $SinPausa) { [void](Read-Host '  Toma la captura y pulsa Enter para continuar') }
}
function Get-R($r) { kubectl --context $Ctx -n $NS get rollout $r -o json | ConvertFrom-Json }
# Espera hasta que el rollout cumpla la condición (scriptblock que recibe el objeto)
function Wait-Rollout($r, [scriptblock]$cond, $max = 240, $msg = '') {
    if ($msg) { Write-Nota $msg }
    for ($i = 0; $i -lt $max; $i += 3) {
        $o = Get-R $r
        if (& $cond $o) { return }
        Start-Sleep -Seconds 3
    }
    Write-Host "  (tiempo de espera agotado)" -ForegroundColor Yellow
}
$EnPausa   = { param($o) $o.status.phase -eq 'Paused' -and $o.status.pauseConditions }
$Saludable = { param($o) $o.status.phase -eq 'Healthy' -and -not $o.status.pauseConditions -and $o.status.stableRS -eq $o.status.currentPodHash }

kubectl config use-context $Ctx | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Host 'No existe el clúster rollouts-lab: ejecuta primero argo-rollouts\instalar.ps1' -ForegroundColor Red; exit 1 }

# =============================================================================
Write-Titulo 'Estado inicial: Argo Rollouts y la app Canary en v1 (azul)'
Write-Cmd 'kubectl -n argo-rollouts get pods'
kubectl -n argo-rollouts get pods
Write-Cmd 'kubectl -n rollouts-demo get rollouts'
kubectl -n $NS get rollouts
Invoke-Ctl -Rollout app-canary -Accion estado
Invoke-Ctl -Rollout app-canary -Accion trafico
Write-Nota 'Se usa un recurso Rollout (no un Deployment). Dashboard: http://localhost:8100'
Wait-Captura 1

# =============================================================================
Write-Titulo 'Canary: nueva versión v2 (amarilla) al 20 % y pausa'
Invoke-Ctl -Rollout app-canary -Accion version -Imagen yellow
Wait-Rollout app-canary $EnPausa -msg 'Esperando la primera etapa (20 %)...'
Invoke-Ctl -Rollout app-canary -Accion estado
Invoke-Ctl -Rollout app-canary -Accion trafico
Write-Nota '1 de 5 pods es v2: ~20 % del tráfico. La pausa no tiene tiempo: espera la promoción manual.'
Wait-Captura 2

# =============================================================================
Write-Titulo 'Promoción manual: pasa a 40 % (pausa de 60 s para validar)'
Invoke-Ctl -Rollout app-canary -Accion promover
Wait-Rollout app-canary { param($o) [int]$o.status.currentStepIndex -ge 3 -and $o.status.pauseConditions } -msg 'Esperando la etapa de 40 %...'
Invoke-Ctl -Rollout app-canary -Accion estado
Invoke-Ctl -Rollout app-canary -Accion trafico
Wait-Captura 3

# =============================================================================
Write-Titulo 'Pausas con tiempo: avanza solo a 60 % y luego a 80 % (pausa manual)'
Wait-Rollout app-canary { param($o) [int]$o.status.currentStepIndex -ge 7 -and $o.status.pauseConditions } -max 300 -msg 'Las pausas de 60 s se cumplen solas; esperando la etapa de 80 %...'
Invoke-Ctl -Rollout app-canary -Accion estado
Invoke-Ctl -Rollout app-canary -Accion trafico
Write-Nota 'En 80 % hay otra pausa sin tiempo: la última validación es manual.'
Wait-Captura 4

# =============================================================================
Write-Titulo 'Promoción manual final: 100 % en v2'
Invoke-Ctl -Rollout app-canary -Accion promover
Wait-Rollout app-canary $Saludable -msg 'Completando el despliegue...'
Invoke-Ctl -Rollout app-canary -Accion estado
Invoke-Ctl -Rollout app-canary -Accion trafico
Wait-Captura 5

# =============================================================================
Write-Titulo 'Simular un problema: v3 con fallas (bad-red) al 20 %'
Invoke-Ctl -Rollout app-canary -Accion version -Imagen bad-red
Wait-Rollout app-canary $EnPausa -msg 'Esperando la etapa de 20 %...'
Invoke-Ctl -Rollout app-canary -Accion estado
Invoke-Ctl -Rollout app-canary -Accion trafico
Write-Nota 'La validación muestra peticiones de la v3 (rojo) y errores: no se debe promover.'
Wait-Captura 6

# =============================================================================
Write-Titulo 'Rollback: abortar el canary y volver a v2'
Invoke-Ctl -Rollout app-canary -Accion abortar
Wait-Rollout app-canary { param($o) $o.status.abort -and $o.status.phase -eq 'Degraded' } -msg 'Retirando la v3...'
Start-Sleep -Seconds 5
Invoke-Ctl -Rollout app-canary -Accion estado
Invoke-Ctl -Rollout app-canary -Accion trafico
Write-Nota 'El abort devolvió el 100 % del tráfico a v2. Se fija de nuevo v2 en el Rollout para dejarlo Healthy:'
Invoke-Ctl -Rollout app-canary -Accion version -Imagen yellow
Wait-Rollout app-canary $Saludable
Write-Cmd 'kubectl -n rollouts-demo get rollout app-canary'
kubectl -n $NS get rollout app-canary
Wait-Captura 7

# =============================================================================
Write-Titulo 'Blue-Green: v2 en preview mientras los usuarios siguen en v1'
Invoke-Ctl -Rollout app-bluegreen -Accion version -Imagen yellow
Wait-Rollout app-bluegreen $EnPausa -msg 'Levantando v2 completa detrás del Service preview...'
Invoke-Ctl -Rollout app-bluegreen -Accion estado
Invoke-Ctl -Rollout app-bluegreen -Accion trafico -Servicio active
Invoke-Ctl -Rollout app-bluegreen -Accion trafico -Servicio preview
Write-Nota 'active (usuarios) = 100 % v1; preview (validación) = 100 % v2.'
Wait-Captura 8

# =============================================================================
Write-Titulo 'Blue-Green: promoción manual, active pasa a v2'
Invoke-Ctl -Rollout app-bluegreen -Accion promover
Wait-Rollout app-bluegreen $Saludable -msg 'Cambiando el Service active a v2...'
Invoke-Ctl -Rollout app-bluegreen -Accion estado
Invoke-Ctl -Rollout app-bluegreen -Accion trafico -Servicio active
Write-Nota 'El cambio es instantáneo: todos los usuarios pasan a v2 a la vez; v1 se mantiene 60 s por si hay que volver.'
Wait-Captura 9

# =============================================================================
Write-Titulo 'Blue-Green: rollback de una versión con fallas'
Invoke-Ctl -Rollout app-bluegreen -Accion version -Imagen bad-red
Wait-Rollout app-bluegreen $EnPausa -msg 'v3 con fallas en preview...'
Invoke-Ctl -Rollout app-bluegreen -Accion trafico -Servicio preview
Invoke-Ctl -Rollout app-bluegreen -Accion abortar
Wait-Rollout app-bluegreen { param($o) $o.status.abort } -max 60
Start-Sleep -Seconds 5
Invoke-Ctl -Rollout app-bluegreen -Accion trafico -Servicio active
Invoke-Ctl -Rollout app-bluegreen -Accion version -Imagen yellow
Wait-Rollout app-bluegreen $Saludable
Invoke-Ctl -Rollout app-bluegreen -Accion estado
Write-Nota 'La v3 nunca llegó a los usuarios: se abortó en preview y active siguió en v2.'
Wait-Captura 10

Write-Host "`nDemostración completa." -ForegroundColor Green
