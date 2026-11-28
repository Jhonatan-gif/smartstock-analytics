# =============================================================================
#  PLAN B (sin Jenkins): construye las imágenes, las publica en el registro
#  local y, con -Desplegar, inicia el pipeline "Entrega continua" de Spinnaker.
#  Hace a mano lo mismo que la etapa "Publicar imágenes · Spinnaker" del Jenkinsfile.
#
#  Uso (desde la raíz del repo):
#     powershell -ExecutionPolicy Bypass -File pipeline-smartstock\spinnaker\publicar-imagenes.ps1 -Desplegar
#     ...\publicar-imagenes.ps1 -Tag v2 -Desplegar
# =============================================================================
param(
    [string]$Tag = ('manual-' + (Get-Date -Format 'MMdd-HHmm')),
    [switch]$Desplegar,
    [string]$Gate = 'http://localhost:8084'
)

$ErrorActionPreference = 'Continue'
$Raiz = Resolve-Path (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) '..\..')
$Reg  = 'localhost:5001'

foreach ($m in 'backend', 'frontend') {
    Write-Host "==> smartstock-$m`:$Tag" -ForegroundColor Cyan
    docker build -t "$Reg/smartstock-$m`:$Tag" -t "$Reg/smartstock-$m`:latest" (Join-Path $Raiz $m)
    if ($LASTEXITCODE -ne 0) { Write-Host "Falló docker build de $m" -ForegroundColor Red; exit 1 }
    docker push -q "$Reg/smartstock-$m`:$Tag"
    docker push -q "$Reg/smartstock-$m`:latest"
    if ($LASTEXITCODE -ne 0) { Write-Host 'No se pudo publicar: ¿está corriendo kind-registry? (instalar-spinnaker.ps1)' -ForegroundColor Red; exit 1 }
}
Write-Host "    OK  imágenes publicadas con la etiqueta $Tag" -ForegroundColor Green

if ($Desplegar) {
    Write-Host '==> Iniciando el pipeline "Entrega continua" en Spinnaker' -ForegroundColor Cyan
    $cuerpo = @{ type = 'manual'; user = 'demo'; parameters = @{ BACKEND_TAG = $Tag; FRONTEND_TAG = $Tag } } | ConvertTo-Json
    Invoke-RestMethod -Method Post -Uri "$Gate/pipelines/smartstock/Entrega%20continua" -ContentType 'application/json' -Body $cuerpo | Out-Null
    Write-Host '    OK  míralo en http://localhost:9900/#/applications/smartstock/executions' -ForegroundColor Green
}
