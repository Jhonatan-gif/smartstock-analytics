# =============================================================================
#  Práctica GitOps con Argo CD — Autor: Jhonatan Tipan
#
#  Prepara todo en tu PC:
#    1. Clúster Kubernetes local (kind "argocd-lab")
#    2. Imagen de la API de SmartStock cargada en el clúster
#    3. Metrics Server (necesario para el HPA)
#    4. Argo CD v3.6.2, con su interfaz en http://localhost:8096
#    5. La aplicación de Argo CD que apunta a este repositorio (Automated Sync)
#
#  Requisitos: Docker Desktop encendido, kind y kubectl
#     winget install Kubernetes.kind      winget install Kubernetes.kubectl
#
#  Uso (desde la raíz del repo, PowerShell):
#     powershell -ExecutionPolicy Bypass -File argocd-gitops\instalar.ps1
#     ...\instalar.ps1 -Borrar          # elimina el clúster
#  Se puede volver a ejecutar: lo que ya existe se reutiliza.
# =============================================================================
param([switch]$Borrar)

$ErrorActionPreference = 'Continue'
$Aqui     = Split-Path -Parent $MyInvocation.MyCommand.Path
$Raiz     = Resolve-Path (Join-Path $Aqui '..')
$Cluster  = 'argocd-lab'
$Contexto = "kind-$Cluster"
$ArgoVer  = 'v3.6.2'
$MetricsVer = 'v0.9.1'

function Write-Paso($t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Write-Ok($t)   { Write-Host "    OK  $t" -ForegroundColor Green }
function Stop-Error($t) { Write-Host "`nERROR: $t" -ForegroundColor Red; exit 1 }
function Invoke-Kubectl { & kubectl --context $Contexto @args }

# kind recién instalado con winget puede no estar en el PATH de esta terminal
if (-not (Get-Command kind -ErrorAction SilentlyContinue)) {
    $w = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet'
    $k = Get-ChildItem (Join-Path $w 'Links'), (Join-Path $w 'Packages') -Filter 'kind.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($k) { $env:Path = "$($k.DirectoryName);$env:Path" }
}
foreach ($h in 'docker', 'kind', 'kubectl') {
    if (-not (Get-Command $h -ErrorAction SilentlyContinue)) { Stop-Error "falta '$h' (ver requisitos al inicio del script)" }
}
if ($Borrar) { kind delete cluster --name $Cluster; exit 0 }
docker info --format '{{.ServerVersion}}' 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { Stop-Error 'Docker Desktop no está encendido' }

# -----------------------------------------------------------------------------
Write-Paso "1/5 Clúster Kubernetes '$Cluster'"
if ((kind get clusters 2>$null) -notcontains $Cluster) {
    kind create cluster --config (Join-Path $Aqui 'kind-argocd.yaml') --wait 180s
    if ($LASTEXITCODE -ne 0) { Stop-Error 'no se pudo crear el clúster' }
} else { Write-Ok 'ya existe, se reutiliza' }

# -----------------------------------------------------------------------------
Write-Paso '2/5 Imagen de la aplicación (smartstock-backend:1.0.0)'
docker build -q -t smartstock-backend:1.0.0 (Join-Path $Raiz 'backend') | Out-Null
if ($LASTEXITCODE -ne 0) { Stop-Error 'falló docker build del backend' }
kind load docker-image smartstock-backend:1.0.0 --name $Cluster | Out-Null
Write-Ok 'imagen construida y cargada en el clúster'

# -----------------------------------------------------------------------------
Write-Paso "3/5 Metrics Server $MetricsVer (métricas de CPU para el HPA)"
Invoke-Kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/$MetricsVer/components.yaml" | Out-Null
# kind usa certificados propios en el kubelet: hay que permitirlos
$args0 = Invoke-Kubectl -n kube-system get deploy metrics-server -o jsonpath='{.spec.template.spec.containers[0].args}'
if ($args0 -notmatch 'kubelet-insecure-tls') {
    $patch = Join-Path $env:TEMP 'metrics-patch.json'
    '[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' | Set-Content -Encoding ascii $patch
    Invoke-Kubectl -n kube-system patch deploy metrics-server --type=json --patch-file $patch | Out-Null
}
Invoke-Kubectl -n kube-system rollout status deploy/metrics-server --timeout=180s | Out-Null
Write-Ok 'Metrics Server listo'

# -----------------------------------------------------------------------------
Write-Paso "4/5 Argo CD $ArgoVer"
Invoke-Kubectl create namespace argocd 2>$null | Out-Null
Invoke-Kubectl apply -n argocd --server-side --force-conflicts -f "https://raw.githubusercontent.com/argoproj/argo-cd/$ArgoVer/manifests/install.yaml" | Out-Null
if ($LASTEXITCODE -ne 0) { Stop-Error 'no se pudo instalar Argo CD (¿hay internet?)' }

# Laboratorio: interfaz por HTTP, lectura sin login y revisión del repo cada 30 s
$cm = Join-Path $env:TEMP 'argocd-cm.yaml'
@"
data:
  users.anonymous.enabled: "true"
  timeout.reconciliation: 30s
"@ | Set-Content -Encoding utf8 $cm
Invoke-Kubectl -n argocd patch configmap argocd-cm --type merge --patch-file $cm | Out-Null
$rbac = Join-Path $env:TEMP 'argocd-rbac.yaml'
@"
data:
  policy.default: role:readonly
"@ | Set-Content -Encoding utf8 $rbac
Invoke-Kubectl -n argocd patch configmap argocd-rbac-cm --type merge --patch-file $rbac | Out-Null
$params = Join-Path $env:TEMP 'argocd-params.yaml'
@"
data:
  server.insecure: "true"
"@ | Set-Content -Encoding utf8 $params
Invoke-Kubectl -n argocd patch configmap argocd-cmd-params-cm --type merge --patch-file $params | Out-Null
Invoke-Kubectl apply -f (Join-Path $Aqui 'argocd\argocd-ui-nodeport.yaml') | Out-Null

Invoke-Kubectl -n argocd rollout restart deploy/argocd-server deploy/argocd-repo-server statefulset/argocd-application-controller | Out-Null
foreach ($r in 'deploy/argocd-server', 'deploy/argocd-repo-server', 'deploy/argocd-redis', 'statefulset/argocd-application-controller') {
    Write-Host "    esperando $r..."
    Invoke-Kubectl -n argocd rollout status $r --timeout=300s | Out-Null
}
Write-Ok 'Argo CD listo en http://localhost:8096'

# -----------------------------------------------------------------------------
Write-Paso '5/5 Aplicación de Argo CD (fuente de verdad: GitHub)'
Invoke-Kubectl apply -f (Join-Path $Aqui 'argocd\application.yaml') | Out-Null
$estado = ''
for ($i = 0; $i -lt 60; $i++) {
    $estado = Invoke-Kubectl -n argocd get application smartstock-api -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>$null
    if ($estado -eq 'Synced/Healthy') { break }
    Start-Sleep -Seconds 5
}
if ($estado -ne 'Synced/Healthy') { Write-Host "    estado actual: $estado (puede tardar un poco más)" -ForegroundColor Yellow }
else { Write-Ok 'smartstock-api: Synced / Healthy' }

$clave = Invoke-Kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}'
$clave = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($clave))

Write-Host "`n================================================================" -ForegroundColor Green
Write-Host ' Todo listo' -ForegroundColor Green
Write-Host '   Argo CD:       http://localhost:8096  (se ve sin login; para operar: admin / ' -NoNewline; Write-Host $clave -NoNewline -ForegroundColor Yellow; Write-Host ')'
Write-Host '   Aplicación:    http://localhost:8095/api/health'
Write-Host '   Demostración:  powershell -ExecutionPolicy Bypass -File argocd-gitops\demo.ps1'
Write-Host '================================================================' -ForegroundColor Green
