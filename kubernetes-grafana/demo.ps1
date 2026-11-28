# =============================================================================
#  Práctica Kubernetes: Deployment y ReplicaSet con GRAFANA
#
#  Despliega Grafana en un clúster local (kind) y demuestra, paso a paso:
#    1. Deployment -> ReplicaSet -> Pods          5. Rolling update (nuevo ReplicaSet)
#    2. Exposición con un Service (navegador)     6. Historial y rollback
#    3. Autorreparación (borrar un pod)           7. ReplicaSet sin Deployment (comparación)
#    4. Escalado (3 -> 5 réplicas)
#  Después de cada paso se detiene: toma la captura y pulsa Enter.
#
#  Requisitos: Docker Desktop encendido, kind y kubectl
#     winget install Kubernetes.kind      winget install Kubernetes.kubectl
#
#  Uso (desde la raíz del repo, PowerShell):
#     powershell -ExecutionPolicy Bypass -File kubernetes-grafana\demo.ps1
#     ...\demo.ps1 -SinPausa      # todo seguido
#     ...\demo.ps1 -Borrar        # elimina el clúster
# =============================================================================
param([switch]$SinPausa, [switch]$Borrar)

$ErrorActionPreference = 'Continue'
$Aqui     = Split-Path -Parent $MyInvocation.MyCommand.Path
$Cluster  = 'grafana-lab'
$Contexto = "kind-$Cluster"
$Url      = 'http://localhost:3030'
$script:paso = 0

function Write-Titulo($t) {
    $script:paso++
    Write-Host ''
    Write-Host ('=' * 78) -ForegroundColor DarkCyan
    Write-Host (" PASO {0}. {1}" -f $script:paso, $t) -ForegroundColor Cyan
    Write-Host ('=' * 78) -ForegroundColor DarkCyan
}
function Write-Nota($t) { Write-Host "  $t" -ForegroundColor Gray }
# Muestra el comando (para la captura) y lo ejecuta
function Invoke-Mostrar {
    Write-Host ''
    Write-Host ("PS> " + ($args -join ' ')) -ForegroundColor Yellow
    & $args[0] $args[1..($args.Count - 1)]
}
function Wait-Captura($n) {
    Write-Host ''
    Write-Host "  [Captura $n]" -ForegroundColor Magenta
    if (-not $SinPausa) { [void](Read-Host '  Toma la captura y pulsa Enter para continuar') }
}
function Get-Version {
    try { (Invoke-RestMethod "$Url/api/health" -TimeoutSec 5).version } catch { 'sin respuesta' }
}

# kind recién instalado con winget puede no estar aún en el PATH de esta terminal
if (-not (Get-Command kind -ErrorAction SilentlyContinue)) {
    $w = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet'
    $k = Get-ChildItem (Join-Path $w 'Links'), (Join-Path $w 'Packages') -Filter 'kind.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($k) { $env:Path = "$($k.DirectoryName);$env:Path" }
}
foreach ($h in 'docker', 'kind', 'kubectl') {
    if (-not (Get-Command $h -ErrorAction SilentlyContinue)) { Write-Host "Falta '$h' (ver requisitos)" -ForegroundColor Red; exit 1 }
}

if ($Borrar) { kind delete cluster --name $Cluster; exit 0 }

docker info --format '{{.ServerVersion}}' 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Host 'Docker Desktop no está encendido' -ForegroundColor Red; exit 1 }

# -----------------------------------------------------------------------------
Write-Host "`nPreparando el clúster '$Cluster'..." -ForegroundColor Cyan
if ((kind get clusters 2>$null) -notcontains $Cluster) {
    kind create cluster --config (Join-Path $Aqui 'kind-grafana.yaml') --wait 180s
    if ($LASTEXITCODE -ne 0) { Write-Host 'No se pudo crear el clúster' -ForegroundColor Red; exit 1 }
}
kubectl config use-context $Contexto | Out-Null
# Estado limpio si se vuelve a ejecutar
kubectl delete -f (Join-Path $Aqui 'extra\replicaset-solo.yaml') --ignore-not-found 2>$null | Out-Null
kubectl -n grafana delete deploy grafana --ignore-not-found 2>$null | Out-Null

# =============================================================================
Write-Titulo 'Aplicar los manifiestos (Namespace, Secret, ConfigMap, Deployment, Service)'
Write-Nota 'kubectl apply envía a Kubernetes el estado deseado escrito en los YAML.'
Invoke-Mostrar kubectl apply -f (Join-Path $Aqui 'k8s')
Invoke-Mostrar kubectl -n grafana rollout status deploy/grafana --timeout=300s
Wait-Captura 1

# =============================================================================
Write-Titulo 'Deployment -> ReplicaSet -> Pods'
Write-Nota 'El Deployment creó UN ReplicaSet, y el ReplicaSet creó los 3 pods.'
Write-Nota 'El nombre del pod empieza con el nombre de su ReplicaSet.'
Invoke-Mostrar kubectl -n grafana get 'deployment,replicaset,pods' -o wide
Write-Host ''
Write-Nota 'Dueño de cada objeto (ownerReferences):'
$pod = kubectl -n grafana get pods -l app=grafana -o jsonpath='{.items[0].metadata.name}'
$rs  = kubectl -n grafana get pod $pod -o jsonpath='{.metadata.ownerReferences[0].kind}/{.metadata.ownerReferences[0].name}'
$dep = kubectl -n grafana get rs ($rs -replace '^ReplicaSet/', '') -o jsonpath='{.metadata.ownerReferences[0].kind}/{.metadata.ownerReferences[0].name}'
Write-Host "    Pod/$pod  --pertenece a-->  $rs  --pertenece a-->  $dep" -ForegroundColor Green
Wait-Captura 2

# =============================================================================
Write-Titulo 'Exposición: Service NodePort -> navegador'
Invoke-Mostrar kubectl -n grafana get service grafana -o wide
Invoke-Mostrar kubectl -n grafana get endpoints grafana
Write-Nota "El Service reparte el tráfico entre los 3 pods. Abriendo $Url ..."
Write-Nota "Versión que responde: Grafana $(Get-Version)"
Write-Nota 'En el dashboard, "Atendido por" muestra el pod que te respondió.'
Write-Nota 'Usuario admin / clave Kubernetes2026 (en el Secret grafana-admin).'
Start-Process $Url
Wait-Captura 3

# =============================================================================
Write-Titulo 'Autorreparación: borrar un pod'
$victima = kubectl -n grafana get pods -l app=grafana -o jsonpath='{.items[0].metadata.name}'
Write-Nota "Se borra el pod $victima. El ReplicaSet ve 2 de 3 y crea uno nuevo."
Invoke-Mostrar kubectl -n grafana delete pod $victima --wait=false
Start-Sleep -Seconds 3
Invoke-Mostrar kubectl -n grafana get pods -l app=grafana
Invoke-Mostrar kubectl -n grafana rollout status deploy/grafana --timeout=180s
Invoke-Mostrar kubectl -n grafana get replicaset
Write-Nota 'El ReplicaSet volvió a 3/3: el pod nuevo tiene otro nombre y menos edad (AGE).'
Wait-Captura 4

# =============================================================================
Write-Titulo 'Escalado: de 3 a 5 réplicas'
Invoke-Mostrar kubectl -n grafana scale deployment grafana --replicas=5
Invoke-Mostrar kubectl -n grafana rollout status deploy/grafana --timeout=180s
Invoke-Mostrar kubectl -n grafana get 'deployment,replicaset,pods'
Write-Nota 'Mismo ReplicaSet, ahora con DESIRED=5. Escalar no crea un ReplicaSet nuevo.'
Wait-Captura 5

# =============================================================================
Write-Titulo 'Rolling update: Grafana 11.3.0 -> 11.4.0'
Write-Nota 'Cambiar la imagen modifica la plantilla del pod: el Deployment crea un ReplicaSet'
Write-Nota 'NUEVO y mueve los pods de a uno (maxSurge=1, maxUnavailable=0): sin caída.'
Invoke-Mostrar kubectl -n grafana set image deployment/grafana grafana=grafana/grafana:11.4.0
kubectl -n grafana annotate deployment/grafana kubernetes.io/change-cause="Actualización a Grafana 11.4.0" --overwrite | Out-Null
Invoke-Mostrar kubectl -n grafana rollout status deploy/grafana --timeout=600s
Invoke-Mostrar kubectl -n grafana get replicaset -o wide
Write-Nota 'Ahora hay 2 ReplicaSets: el nuevo con 5 pods y el viejo con 0 (guardado para el rollback).'
Write-Nota "Versión que responde: Grafana $(Get-Version)"
Wait-Captura 6

# =============================================================================
Write-Titulo 'Historial y rollback'
Invoke-Mostrar kubectl -n grafana rollout history deployment/grafana
Invoke-Mostrar kubectl -n grafana rollout undo deployment/grafana
Invoke-Mostrar kubectl -n grafana rollout status deploy/grafana --timeout=600s
Invoke-Mostrar kubectl -n grafana get replicaset -o wide
Write-Nota 'El rollback reactivó el ReplicaSet anterior (5 pods) y dejó el de 11.4.0 en 0.'
Write-Nota "Versión que responde: Grafana $(Get-Version)"
Invoke-Mostrar kubectl -n grafana scale deployment grafana --replicas=3
Wait-Captura 7

# =============================================================================
Write-Titulo 'Comparación: ReplicaSet sin Deployment'
Invoke-Mostrar kubectl apply -f (Join-Path $Aqui 'extra\replicaset-solo.yaml')
Start-Sleep -Seconds 5
Invoke-Mostrar kubectl -n grafana get replicaset grafana-rs-solo
Write-Nota 'Se cambia la imagen del ReplicaSet a 11.4.0...'
Invoke-Mostrar kubectl -n grafana set image replicaset/grafana-rs-solo grafana=grafana/grafana:11.4.0
Write-Host ''
Write-Host 'PS> kubectl -n grafana get pods -l app=grafana-rs-solo (con su imagen)' -ForegroundColor Yellow
kubectl -n grafana get pods -l app=grafana-rs-solo -o custom-columns='POD:.metadata.name,IMAGEN:.spec.containers[0].image,ESTADO:.status.phase'
Write-Nota 'Los pods siguen con 11.3.0: un ReplicaSet solo garantiza la CANTIDAD de pods,'
Write-Nota 'no actualiza los existentes. El Deployment es el que hace rolling update y rollback.'
Wait-Captura 8
kubectl delete -f (Join-Path $Aqui 'extra\replicaset-solo.yaml') | Out-Null

Write-Host "`nPráctica completa. Grafana sigue en $Url" -ForegroundColor Green
Write-Host 'Para borrar todo: powershell -ExecutionPolicy Bypass -File kubernetes-grafana\demo.ps1 -Borrar'
