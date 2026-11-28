# =============================================================================
#  Laboratorio de ENTREGA CONTINUA con Spinnaker — SmartStock Analytics
#
#  Levanta en tu PC:
#    1. Registro de imágenes local (localhost:5001), donde Jenkins publica.
#    2. Clúster Kubernetes (kind "spinnaker").
#    3. Halyard (instalador de Spinnaker) + MinIO (almacenamiento) en el clúster.
#    4. Spinnaker conectado a Kubernetes y a tu Jenkins (contenedor "jenkins").
#    5. La aplicación "smartstock" con sus pipelines.
#
#  Requisitos: Docker Desktop con >= 10 GB de memoria, kind y kubectl
#     winget install Kubernetes.kind
#     winget install Kubernetes.kubectl
#
#  Uso (desde la raíz del repo, PowerShell):
#     powershell -ExecutionPolicy Bypass -File pipeline-smartstock\spinnaker\instalar-spinnaker.ps1
#     ...\instalar-spinnaker.ps1 -SoloJenkins   # reconecta Jenkins (si se reinició)
#     ...\instalar-spinnaker.ps1 -Borrar        # elimina todo el laboratorio
#  Se puede volver a ejecutar sin problema: lo que ya existe se reutiliza.
# =============================================================================
param(
    [switch]$Borrar,
    [switch]$SoloJenkins,
    [string]$Version = ''   # versión de Spinnaker; vacío = la última estable
)

$ErrorActionPreference = 'Continue'
$Cluster  = 'spinnaker'
$Contexto = "kind-$Cluster"
$Aqui     = Split-Path -Parent $MyInvocation.MyCommand.Path
$Raiz     = Resolve-Path (Join-Path $Aqui '..\..')

function Write-Paso($t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Write-Ok($t)   { Write-Host "    OK  $t" -ForegroundColor Green }
function Write-Aviso($t){ Write-Host "    !!  $t" -ForegroundColor Yellow }
function Stop-Error($t) { Write-Host "`nERROR: $t" -ForegroundColor Red; exit 1 }

# Ejecuta un comando nativo y corta el script si falla
function Invoke-Comando {
    & $args[0] $args[1..($args.Count - 1)]
    if ($LASTEXITCODE -ne 0) { Stop-Error "falló: $($args -join ' ')" }
}
function Invoke-Kubectl { & kubectl --context $Contexto @args }
# Redes Docker de un contenedor -> objeto { nombreRed: { IPAddress, ... } }
function Get-Redes($contenedor) { docker inspect -f '{{json .NetworkSettings.Networks}}' $contenedor | ConvertFrom-Json }
# hal se ejecuta dentro del pod de Halyard
function Invoke-Hal     { & kubectl --context $Contexto -n spinnaker exec deploy/halyard -- hal @args }
function Invoke-HalStdin([string]$Entrada) {
    $Entrada | & kubectl --context $Contexto -n spinnaker exec -i deploy/halyard -- hal @args
}

# -----------------------------------------------------------------------------
if ($Borrar) {
    Write-Paso 'Eliminando el laboratorio de Spinnaker'
    kind delete cluster --name $Cluster
    docker rm -f kind-registry 2>$null | Out-Null
    docker network disconnect kind jenkins 2>$null | Out-Null
    Write-Ok 'Listo'
    exit 0
}

# Recién instalado con winget, kind no está en el PATH de una terminal ya abierta: buscarlo
if (-not (Get-Command kind -ErrorAction SilentlyContinue)) {
    $winget = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet'
    $kindExe = Get-ChildItem (Join-Path $winget 'Links'), (Join-Path $winget 'Packages') -Filter 'kind.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($kindExe) {
        $env:Path = "$($kindExe.DirectoryName);$env:Path"
        Write-Host "    (kind encontrado en $($kindExe.DirectoryName))"
    }
}

foreach ($h in 'docker', 'kind', 'kubectl') {
    if (-not (Get-Command $h -ErrorAction SilentlyContinue)) { Stop-Error "falta '$h' (ver requisitos al inicio del script)" }
}
docker info --format '{{.ServerVersion}}' 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { Stop-Error 'Docker Desktop no está encendido' }

# -----------------------------------------------------------------------------
# Jenkins -> Spinnaker: Igor (el servicio de Spinnaker que habla con Jenkins)
# llega al contenedor "jenkins" por la red Docker "kind".
function Connect-Jenkins {
    Write-Paso 'Conectando Jenkins con Spinnaker'
    $estado = docker inspect -f '{{.State.Running}}' jenkins 2>$null
    if ($estado -ne 'true') {
        Write-Aviso 'El contenedor "jenkins" no está corriendo: Spinnaker funcionará sin el trigger de Jenkins.'
        Write-Aviso 'Enciéndelo (cd pipeline-smartstock\infra; docker compose up -d) y ejecuta este script con -SoloJenkins.'
        return $false
    }
    if (-not (Get-Redes jenkins).kind) { Invoke-Comando docker network connect kind jenkins }
    $ip = (Get-Redes jenkins).kind.IPAddress
    if (-not $ip) { Stop-Error 'no se pudo obtener la IP de Jenkins en la red kind' }
    @"
apiVersion: v1
kind: Service
metadata: { name: jenkins, namespace: spinnaker }
spec:
  ports: [{ port: 8080, targetPort: 8080 }]
---
apiVersion: v1
kind: Endpoints
metadata: { name: jenkins, namespace: spinnaker }
subsets:
  - addresses: [{ ip: $ip }]
    ports: [{ port: 8080 }]
"@ | Invoke-Kubectl apply -f - | Out-Null
    Write-Ok "Jenkins visible en el clúster como http://jenkins.spinnaker:8080 (IP $ip)"

    # Credenciales de Jenkins: las mismas de pipeline-smartstock\infra\.env
    $envFile = Join-Path $Raiz 'pipeline-smartstock\infra\.env'
    $usuario = 'admin'; $clave = ''
    if (Test-Path $envFile) {
        foreach ($l in Get-Content $envFile) {
            if ($l -match '^\s*JENKINS_ADMIN_USER\s*=\s*(.+?)\s*$')     { $usuario = $Matches[1].Trim('"') }
            if ($l -match '^\s*JENKINS_ADMIN_PASSWORD\s*=\s*(.+?)\s*$') { $clave   = $Matches[1].Trim('"') }
        }
    }
    if (-not $clave) {
        $seguro = Read-Host "Contraseña de Jenkins para '$usuario'" -AsSecureString
        $clave = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($seguro))
    }
    Invoke-Hal config ci jenkins enable | Out-Null
    Invoke-HalStdin $clave config ci jenkins master add jenkins-local --address http://jenkins.spinnaker:8080 --username $usuario --password 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Invoke-HalStdin $clave config ci jenkins master edit jenkins-local --address http://jenkins.spinnaker:8080 --username $usuario --password | Out-Null
    }
    Write-Ok "Spinnaker usará Jenkins con el usuario '$usuario'"
    return $true
}

if ($SoloJenkins) {
    if (Connect-Jenkins) {
        Write-Paso 'Aplicando la configuración (hal deploy apply)'
        Invoke-Hal deploy apply
    }
    exit 0
}

# Memoria de Docker: Spinnaker son ~10 microservicios Java
$memGB = [math]::Round(([double](docker info --format '{{.MemTotal}}')) / 1GB, 1)
if ($memGB -lt 9) {
    Write-Aviso "Docker tiene $memGB GB de memoria; Spinnaker necesita ~10 GB."
    Write-Aviso 'Sube la memoria en %UserProfile%\.wslconfig (ver GUIA-SPINNAKER.md) o algunos pods quedarán en Pending.'
}

# -----------------------------------------------------------------------------
Write-Paso '1/7 Registro de imágenes local (localhost:5001)'
if ((docker inspect -f '{{.State.Running}}' kind-registry 2>$null) -ne 'true') {
    docker rm -f kind-registry 2>$null | Out-Null
    Invoke-Comando docker run -d --restart=always -p 127.0.0.1:5001:5000 --name kind-registry registry:2
}
Write-Ok 'kind-registry corriendo'

# -----------------------------------------------------------------------------
Write-Paso "2/7 Clúster Kubernetes '$Cluster' (kind)"
if ((kind get clusters 2>$null) -notcontains $Cluster) {
    Invoke-Comando kind create cluster --config (Join-Path $Aqui 'kind-spinnaker.yaml') --wait 180s
} else {
    Write-Ok 'ya existe, se reutiliza'
}
# El nodo descarga "localhost:5001/..." desde el contenedor kind-registry
foreach ($nodo in (kind get nodes --name $Cluster)) {
    Invoke-Comando docker exec $nodo mkdir -p /etc/containerd/certs.d/localhost:5001
    "[host.`"http://kind-registry:5000`"]" | docker exec -i $nodo cp /dev/stdin /etc/containerd/certs.d/localhost:5001/hosts.toml
}
if (-not (Get-Redes kind-registry).kind) { Invoke-Comando docker network connect kind kind-registry }
@"
apiVersion: v1
kind: ConfigMap
metadata: { name: local-registry-hosting, namespace: kube-public }
data:
  localRegistryHosting.v1: |
    host: "localhost:5001"
"@ | Invoke-Kubectl apply -f - | Out-Null
Write-Ok 'clúster listo y conectado al registro'

# -----------------------------------------------------------------------------
Write-Paso '3/7 Halyard y MinIO'
Invoke-Kubectl apply -f (Join-Path $Aqui 'k8s\halyard.yaml')
Invoke-Kubectl apply -f (Join-Path $Aqui 'k8s\minio.yaml')
Invoke-Kubectl -n spinnaker rollout status deploy/minio   --timeout=300s
Invoke-Kubectl -n spinnaker rollout status deploy/halyard --timeout=600s
if ($LASTEXITCODE -ne 0) { Stop-Error 'Halyard no arrancó (kubectl -n spinnaker describe pod -l app=halyard)' }

Write-Host '    Esperando al demonio de Halyard...'
$listo = $false
for ($i = 0; $i -lt 60; $i++) {
    Invoke-Hal config 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { $listo = $true; break }
    Start-Sleep -Seconds 5
}
if (-not $listo) { Stop-Error 'Halyard no responde (kubectl -n spinnaker logs deploy/halyard)' }
Write-Ok 'Halyard responde'

# -----------------------------------------------------------------------------
Write-Paso '4/7 Configurando Spinnaker con Halyard'
if (-not $Version) {
    $Version = (Invoke-Hal version latest -q 2>$null | Select-Object -Last 1).Trim()
    if (-not $Version) { Stop-Error 'no se pudo consultar la última versión (¿hay internet?). Usa -Version x.y.z' }
}
Invoke-Hal config version edit --version $Version | Out-Null
Write-Ok "versión de Spinnaker: $Version"

Invoke-Hal config provider kubernetes enable | Out-Null
Invoke-Hal config provider kubernetes account add k8s-local --service-account true 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { Invoke-Hal config provider kubernetes account edit k8s-local --service-account true | Out-Null }
Write-Ok 'cuenta Kubernetes "k8s-local" (cuenta de servicio del clúster)'

Invoke-Comando kubectl --context $Contexto -n spinnaker exec deploy/halyard -- hal config deploy edit --type distributed --account-name k8s-local --location spinnaker
Write-Ok 'Spinnaker se instalará en el namespace "spinnaker"'

Invoke-HalStdin 'spinnaker-lab-123' config storage s3 edit --endpoint http://minio.spinnaker:9000 --access-key-id spinnaker --secret-access-key --bucket spinnaker --path-style-access true --region us-east-1 | Out-Null
Invoke-Hal config storage edit --type s3 | Out-Null
# MinIO no soporta el versionado de buckets que Front50 activa por defecto
Invoke-Kubectl -n spinnaker exec deploy/halyard -- bash -c "mkdir -p ~/.hal/default/profiles && echo 'spinnaker.s3.versioning: false' > ~/.hal/default/profiles/front50-local.yml"
Write-Ok 'almacenamiento: MinIO (S3)'

# Deck y Gate se abren desde tu PC en estos puertos (también fija CORS)
Invoke-Hal config security ui edit --override-base-url http://localhost:9900 | Out-Null
Invoke-Hal config security api edit --override-base-url http://localhost:8084 | Out-Null
Write-Ok 'URLs: Deck http://localhost:9900 · Gate http://localhost:8084'

# -----------------------------------------------------------------------------
Write-Paso '5/7 Integración con Jenkins'
Connect-Jenkins | Out-Null

# -----------------------------------------------------------------------------
Write-Paso '6/7 Desplegando Spinnaker (hal deploy apply) — tarda 10-20 min la primera vez'
Invoke-Hal deploy apply
if ($LASTEXITCODE -ne 0) { Stop-Error 'hal deploy apply falló (revisa el mensaje de arriba)' }
Invoke-Kubectl apply -f (Join-Path $Aqui 'k8s\exponer-ui.yaml') | Out-Null

$servicios = 'spin-redis', 'spin-front50', 'spin-clouddriver', 'spin-orca', 'spin-echo', 'spin-rosco', 'spin-igor', 'spin-gate', 'spin-deck'
foreach ($s in $servicios) {
    Invoke-Kubectl -n spinnaker get deploy $s 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { continue }
    Write-Host "    esperando $s..."
    Invoke-Kubectl -n spinnaker rollout status deploy/$s --timeout=1200s | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Aviso "$s no quedó listo a tiempo (kubectl -n spinnaker get pods)" } else { Write-Ok $s }
}

# -----------------------------------------------------------------------------
Write-Paso '7/7 Aplicación y pipelines de SmartStock'
& powershell -ExecutionPolicy Bypass -File (Join-Path $Aqui 'cargar-pipelines.ps1')

Write-Host "`n================================================================" -ForegroundColor Green
Write-Host ' Spinnaker listo' -ForegroundColor Green
Write-Host '   Deck (interfaz):   http://localhost:9900/#/applications/smartstock/executions'
Write-Host '   SmartStock staging:    http://localhost:8091'
Write-Host '   SmartStock producción: http://localhost:8092'
Write-Host '   Publicar y desplegar sin Jenkins: pipeline-smartstock\spinnaker\publicar-imagenes.ps1 -Desplegar'
Write-Host '================================================================' -ForegroundColor Green
