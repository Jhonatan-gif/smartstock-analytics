# =============================================================================
#  Demostración GitOps con Argo CD — Autor: Jhonatan Tipan
#
#  Paso a paso (se detiene para tomar cada captura):
#    1. La aplicación en Argo CD: Synced / Healthy, con Automated Sync
#    2. Recursos creados desde Git: Deployment (2 réplicas), Service, HPA
#    3. Acceso a la aplicación por el Service NodePort
#    4. HPA: carga de CPU -> sube réplicas; sin carga -> vuelve a 2
#    5. GitOps: un commit en GitHub -> Argo CD sincroniza solo
#    6. Self-heal: se borra el Service a mano -> Argo CD lo recrea
#
#  Requisito: haber ejecutado antes argocd-gitops\instalar.ps1
#  Uso:  powershell -ExecutionPolicy Bypass -File argocd-gitops\demo.ps1
#        ...\demo.ps1 -SinPausa        # todo seguido
#        ...\demo.ps1 -SinCambioGit    # omite el paso 5 (no hace commit/push)
# =============================================================================
param([switch]$SinPausa, [switch]$SinCambioGit)

$ErrorActionPreference = 'Continue'
$Aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$Raiz = Resolve-Path (Join-Path $Aqui '..')
$Ctx  = 'kind-argocd-lab'
$NS   = 'smartstock'
$script:paso = 0

function Write-Titulo($t) {
    $script:paso++
    Write-Host ''; Write-Host ('=' * 78) -ForegroundColor DarkCyan
    Write-Host (" PASO {0}. {1}" -f $script:paso, $t) -ForegroundColor Cyan
    Write-Host ('=' * 78) -ForegroundColor DarkCyan
}
function Write-Nota($t) { Write-Host "  $t" -ForegroundColor Gray }
function Invoke-Mostrar {
    Write-Host ''; Write-Host ("PS> " + ($args -join ' ')) -ForegroundColor Yellow
    & $args[0] $args[1..($args.Count - 1)]
}
function Wait-Captura($n) {
    Write-Host ''; Write-Host "  [Captura $n]" -ForegroundColor Magenta
    if (-not $SinPausa) { [void](Read-Host '  Toma la captura y pulsa Enter para continuar') }
}
function Get-Estado { kubectl --context $Ctx -n argocd get application smartstock-api -o jsonpath='{.status.sync.status} / {.status.health.status} · revisión {.status.sync.revision}' }
function Get-Replicas { kubectl --context $Ctx -n $NS get deploy smartstock-api -o jsonpath='{.status.readyReplicas}' }

kubectl config use-context $Ctx | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Host 'No existe el clúster argocd-lab: ejecuta primero argocd-gitops\instalar.ps1' -ForegroundColor Red; exit 1 }

# =============================================================================
Write-Titulo 'Aplicación en Argo CD (fuente de verdad: GitHub)'
Invoke-Mostrar kubectl -n argocd get applications
Write-Host ''
Write-Nota "Estado: $(Get-Estado)"
Write-Nota 'Repositorio, rama, carpeta y política de sincronización:'
$app = kubectl -n argocd get application smartstock-api -o json | ConvertFrom-Json
Write-Host "    repo:       $($app.spec.source.repoURL)"
Write-Host "    rama:       $($app.spec.source.targetRevision)"
Write-Host "    ruta:       $($app.spec.source.path)"
Write-Host "    automated:  prune=$($app.spec.syncPolicy.automated.prune) selfHeal=$($app.spec.syncPolicy.automated.selfHeal)"
Write-Nota 'Abriendo la interfaz de Argo CD: http://localhost:8096'
Start-Process 'http://localhost:8096/applications/argocd/smartstock-api'
Wait-Captura 1

# =============================================================================
Write-Titulo 'Recursos creados por Argo CD: Deployment, Service y HPA'
Invoke-Mostrar kubectl -n $NS get 'deployment,replicaset,pods,service,hpa' -o wide
Write-Nota 'Deployment con 2 réplicas, Service NodePort 30081 y HPA de 2 a 5 réplicas al 50 % de CPU.'
Wait-Captura 2

# =============================================================================
Write-Titulo 'Acceso a la aplicación (Service NodePort -> http://localhost:8095)'
Write-Host ''; Write-Host 'PS> Invoke-RestMethod http://localhost:8095/api/health' -ForegroundColor Yellow
try { Invoke-RestMethod http://localhost:8095/api/health | Format-List } catch { Write-Host "  sin respuesta: $($_.Exception.Message)" -ForegroundColor Red }
Invoke-Mostrar kubectl -n $NS get endpoints smartstock-api
Start-Process 'http://localhost:8095/api/health'
Wait-Captura 3

# =============================================================================
Write-Titulo 'HPA: escalar con carga de CPU y volver a 2 sin carga'
Invoke-Mostrar kubectl -n $NS top pods
Write-Nota 'Se lanzan 4 pods que hacen peticiones sin parar a la API...'
foreach ($i in 1..4) {
    kubectl -n $NS run "carga-$i" --image=busybox:1.36 --restart=Never --labels=rol=carga -- sh -c 'while true; do wget -q -O- http://smartstock-api/api/health >/dev/null 2>&1; done' | Out-Null
}
$max = 0
for ($i = 0; $i -lt 20; $i++) {
    Start-Sleep -Seconds 15
    $hpa = kubectl -n $NS get hpa smartstock-api --no-headers
    Write-Host ("  [{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), ($hpa -replace '\s+', ' '))
    $r = [int](kubectl -n $NS get hpa smartstock-api -o jsonpath='{.status.currentReplicas}')
    if ($r -gt $max) { $max = $r }
    if ($max -ge 4) { break }
}
Invoke-Mostrar kubectl -n $NS get pods -l app=smartstock-api
Write-Nota "El HPA subió a $max réplicas por la carga de CPU."
Wait-Captura 4

Write-Nota 'Se quita la carga; el HPA baja a 2 tras 1 minuto estable...'
kubectl -n $NS delete pod -l rol=carga --wait=false | Out-Null
for ($i = 0; $i -lt 24; $i++) {
    Start-Sleep -Seconds 15
    $hpa = kubectl -n $NS get hpa smartstock-api --no-headers
    Write-Host ("  [{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), ($hpa -replace '\s+', ' '))
    if ([int](kubectl -n $NS get hpa smartstock-api -o jsonpath='{.status.currentReplicas}') -le 2) { break }
}
Invoke-Mostrar kubectl -n $NS describe hpa smartstock-api
Wait-Captura 5

# =============================================================================
if (-not $SinCambioGit) {
    Write-Titulo 'GitOps: un commit en GitHub y Argo CD sincroniza solo'
    $dep = Join-Path $Aqui 'manifests\deployment.yml'
    $txt = Get-Content $dep -Raw -Encoding UTF8
    $actual = if ($txt -match 'version: "2\.0"') { '2.0' } else { '1.0' }
    $nueva  = if ($actual -eq '1.0') { '2.0' } else { '1.0' }
    Write-Nota "Se cambia la versión de la aplicación en deployment.yml: $actual -> $nueva"
    $txt = $txt -replace "version: `"$actual`"", "version: `"$nueva`"" -replace "value: `"$actual`"", "value: `"$nueva`""
    [IO.File]::WriteAllText($dep, $txt, (New-Object Text.UTF8Encoding $false))
    Invoke-Mostrar git -C $Raiz diff --stat
    git -C $Raiz add $dep
    # Si Git no tiene identidad configurada en esta PC, se usa la del autor
    $id = @()
    if (-not (git -C $Raiz config user.name)) { $id = @('-c', 'user.name=Jhonatan Tipan', '-c', 'user.email=138954254+Jhonatan-gif@users.noreply.github.com') }
    git -C $Raiz @id commit -q -m "gitops: smartstock-api versión $nueva"
    Invoke-Mostrar git -C $Raiz push -q origin HEAD
    $commit = (git -C $Raiz rev-parse HEAD).Substring(0, 7)
    Write-Nota "Commit $commit subido. Argo CD revisa el repositorio cada 30 s..."
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Seconds 5
        $rev = kubectl -n argocd get application smartstock-api -o jsonpath='{.status.sync.revision}'
        if ($rev -and $rev.StartsWith($commit)) { break }
    }
    kubectl -n $NS rollout status deploy/smartstock-api --timeout=180s | Out-Null
    Write-Nota "Estado: $(Get-Estado)"
    Invoke-Mostrar kubectl -n $NS get pods -l app=smartstock-api -L version
    Write-Host ''; Write-Host 'PS> historial de sincronizaciones de Argo CD' -ForegroundColor Yellow
    (kubectl -n argocd get application smartstock-api -o json | ConvertFrom-Json).status.history |
        ForEach-Object { "    revisión $($_.revision.Substring(0,7)) · desplegada $($_.deployedAt)" }
    Wait-Captura 6
}

# =============================================================================
Write-Titulo 'Self-heal: se borra el Service a mano y Argo CD lo recrea'
Invoke-Mostrar kubectl -n $NS delete service smartstock-api
for ($i = 0; $i -lt 24; $i++) {
    Start-Sleep -Seconds 5
    kubectl -n $NS get service smartstock-api 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { break }
}
Invoke-Mostrar kubectl -n $NS get service smartstock-api
Write-Nota "Estado: $(Get-Estado)"
Write-Nota 'Argo CD detectó que el clúster ya no coincidía con Git y recreó el Service.'
Wait-Captura 7

Write-Host "`nDemostración completa." -ForegroundColor Green
