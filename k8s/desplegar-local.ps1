# =============================================================================
#  Despliegue LOCAL en Kubernetes (kind) — mismo proceso que el job
#  deploy-kubernetes de CircleCI, pero en tu PC. Útil para la demo en vivo.
#
#  Requisitos: Docker Desktop encendido, kind y kubectl:
#     winget install Kubernetes.kind
#     winget install Kubernetes.kubectl
#
#  Uso (desde la raíz del repo):
#     powershell -ExecutionPolicy Bypass -File k8s\desplegar-local.ps1
#     powershell -ExecutionPolicy Bypass -File k8s\desplegar-local.ps1 -Borrar
# =============================================================================
param([switch]$Borrar)

$ErrorActionPreference = 'Stop'
$cluster = 'smartstock'

function Paso($t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Ejecutar { & $args[0] $args[1..($args.Count - 1)]; if ($LASTEXITCODE -ne 0) { throw "Falló: $($args -join ' ')" } }

if ($Borrar) {
    Paso "Borrando clúster $cluster"
    kind delete cluster --name $cluster
    exit 0
}

foreach ($h in 'docker', 'kind', 'kubectl') {
    if (-not (Get-Command $h -ErrorAction SilentlyContinue)) { throw "Falta '$h'. Revisa los requisitos al inicio del script." }
}

Paso "Clúster kind '$cluster'"
if ((kind get clusters) -notcontains $cluster) {
    Ejecutar kind create cluster --name $cluster --wait 120s
} else {
    Write-Host "Ya existe, se reutiliza"
}
Ejecutar kubectl config use-context "kind-$cluster"

Paso "Construyendo imágenes Docker"
Ejecutar docker build -t smartstock-backend:ci backend
Ejecutar docker build -t smartstock-frontend:ci frontend

Paso "Cargando imágenes en el clúster"
Ejecutar kind load docker-image smartstock-backend:ci smartstock-frontend:ci --name $cluster

Paso "kubectl apply"
Ejecutar kubectl apply -f k8s/namespace.yaml
Ejecutar kubectl apply -f k8s/backend.yaml -f k8s/frontend.yaml
# fuerza un rollout nuevo aunque el tag sea el mismo (imagen reconstruida)
Ejecutar kubectl -n smartstock rollout restart deploy/backend deploy/frontend

Paso "Esperando rollout"
Ejecutar kubectl -n smartstock rollout status deploy/backend --timeout=180s
Ejecutar kubectl -n smartstock rollout status deploy/frontend --timeout=180s

Paso "Prueba de humo"
$bash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
if (-not (Test-Path $bash)) { $bash = 'bash' }
& $bash k8s/smoke-test.sh
$resultado = $LASTEXITCODE

Paso "Estado del clúster"
kubectl -n smartstock get all -o wide

Write-Host "`nPara abrir la app:  kubectl -n smartstock port-forward svc/frontend 8080:80   ->  http://localhost:8080"
Write-Host "Para borrar todo:    powershell -ExecutionPolicy Bypass -File k8s\desplegar-local.ps1 -Borrar"
exit $resultado
