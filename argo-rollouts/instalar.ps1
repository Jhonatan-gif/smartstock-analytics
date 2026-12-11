# =============================================================================
#  Taller Argo Rollouts — Autor: Jhonatan Tipan
#
#  Prepara en tu PC:
#    1. Clúster Kubernetes local (kind "rollouts-lab")
#    2. Argo Rollouts v1.10.2 (controlador) y su dashboard en http://localhost:8100
#    3. Dos aplicaciones con v1 (azul): una Canary y una Blue-Green
#
#  Requisitos: Docker Desktop encendido, kind y kubectl
#  Uso (desde la raíz del repo, PowerShell):
#     powershell -ExecutionPolicy Bypass -File argo-rollouts\instalar.ps1
#     ...\instalar.ps1 -Borrar        # elimina el clúster
# =============================================================================
param([switch]$Borrar)

$ErrorActionPreference = 'Continue'
$Aqui     = Split-Path -Parent $MyInvocation.MyCommand.Path
$Cluster  = 'rollouts-lab'
$Ctx      = "kind-$Cluster"
$Version  = 'v1.10.2'
$Base     = "https://github.com/argoproj/argo-rollouts/releases/download/$Version"

function Write-Paso($t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Write-Ok($t)   { Write-Host "    OK  $t" -ForegroundColor Green }
function Stop-Error($t) { Write-Host "`nERROR: $t" -ForegroundColor Red; exit 1 }
function Invoke-K { & kubectl --context $Ctx @args }

if (-not (Get-Command kind -ErrorAction SilentlyContinue)) {
    $w = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet'
    $k = Get-ChildItem (Join-Path $w 'Links'), (Join-Path $w 'Packages') -Filter 'kind.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($k) { $env:Path = "$($k.DirectoryName);$env:Path" }
}
foreach ($h in 'docker', 'kind', 'kubectl') {
    if (-not (Get-Command $h -ErrorAction SilentlyContinue)) { Stop-Error "falta '$h'" }
}
if ($Borrar) { kind delete cluster --name $Cluster; exit 0 }
docker info --format '{{.ServerVersion}}' 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { Stop-Error 'Docker Desktop no está encendido' }

# -----------------------------------------------------------------------------
Write-Paso "1/4 Clúster Kubernetes '$Cluster'"
if ((kind get clusters 2>$null) -notcontains $Cluster) {
    # kind falla si hay varios clústeres encendidos: se detienen los otros (no se borran)
    $otros = @(docker ps --format '{{.Names}}' | Where-Object { $_ -like '*-control-plane' })
    if ($otros) { Write-Host "    deteniendo otros clústeres kind: $($otros -join ', ') (docker start <nombre> los reactiva)"; docker stop @otros | Out-Null }
    kind create cluster --config (Join-Path $Aqui 'infra\kind-rollouts.yaml') --wait 180s
    if ($LASTEXITCODE -ne 0) { Stop-Error 'no se pudo crear el clúster' }
} else { Write-Ok 'ya existe, se reutiliza' }

# -----------------------------------------------------------------------------
Write-Paso "2/4 Argo Rollouts $Version"
Invoke-K create namespace argo-rollouts 2>$null | Out-Null
Invoke-K apply -n argo-rollouts --server-side --force-conflicts -f "$Base/install.yaml" | Out-Null
if ($LASTEXITCODE -ne 0) { Stop-Error 'no se pudo instalar Argo Rollouts (¿hay internet?)' }
Invoke-K -n argo-rollouts rollout status deploy/argo-rollouts --timeout=300s | Out-Null
Write-Ok 'controlador listo'

Write-Paso '3/4 Dashboard de Argo Rollouts'
Invoke-K apply -n argo-rollouts -f "$Base/dashboard-install.yaml" | Out-Null
Invoke-K apply -f (Join-Path $Aqui 'infra\dashboard-nodeport.yaml') | Out-Null
Invoke-K -n argo-rollouts rollout status deploy/argo-rollouts-dashboard --timeout=300s | Out-Null
Write-Ok 'dashboard en http://localhost:8100'

# -----------------------------------------------------------------------------
Write-Paso '4/4 Aplicaciones v1 (azul): Canary y Blue-Green'
Invoke-K create namespace rollouts-demo 2>$null | Out-Null
Invoke-K -n rollouts-demo apply -f (Join-Path $Aqui 'manifests\canary') -f (Join-Path $Aqui 'manifests\bluegreen') | Out-Null
foreach ($r in 'app-canary', 'app-bluegreen') {
    $fase = ''
    for ($i = 0; $i -lt 60; $i++) {
        $fase = Invoke-K -n rollouts-demo get rollout $r -o jsonpath='{.status.phase}'
        if ($fase -eq 'Healthy') { break }
        Start-Sleep -Seconds 5
    }
    if ($fase -eq 'Healthy') { Write-Ok "$r Healthy" } else { Write-Host "    $r todavía en $fase (descargando imagen)" -ForegroundColor Yellow }
}

Write-Host "`n================================================================" -ForegroundColor Green
Write-Host ' Todo listo' -ForegroundColor Green
Write-Host '   Dashboard Argo Rollouts: http://localhost:8100'
Write-Host '   App Canary:              http://localhost:8097'
Write-Host '   App Blue-Green active:   http://localhost:8098   preview: http://localhost:8099'
Write-Host '   Demostración:            powershell -ExecutionPolicy Bypass -File argo-rollouts\demo.ps1'
Write-Host '================================================================' -ForegroundColor Green
