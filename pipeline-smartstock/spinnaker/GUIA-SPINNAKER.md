# Entrega continua con Spinnaker — SmartStock Analytics

**Jenkins hace la integración continua (CI)** y **Spinnaker hace la entrega continua (CD)**. Jenkins prueba el código y publica las imágenes Docker; Spinnaker las despliega en Kubernetes por etapas, con prueba de humo, aprobación manual y rollback.

```
 GitHub ──push──► JENKINS (CI) ─────────────────────────► SPINNAKER (CD) ──────────────────────────► KUBERNETES (kind)
                  lint · audit · pruebas · Sonar          trigger Jenkins (lee spinnaker.properties)   namespace smartstock-staging
                  docker build                            1 Versión a desplegar                        namespace smartstock-prod
                  docker push localhost:5001 ──imagen──►  2 Deploy a staging
                  archiva spinnaker.properties            3 Prueba de humo · staging
                                                          4 ¿Promover a producción?  (aprobación)
                                                          5 Deploy a producción
                                                          6 Prueba de humo · producción
                                                          + pipeline "Rollback producción"
```

---

## 1. Archivos

```
pipeline-smartstock/spinnaker/
├── instalar-spinnaker.ps1      → instala todo el laboratorio (idempotente; -Borrar, -SoloJenkins)
├── cargar-pipelines.ps1        → crea la aplicación y los pipelines vía API (Gate)
├── publicar-imagenes.ps1       → plan B sin Jenkins: build + push + iniciar pipeline
├── kind-spinnaker.yaml         → clúster Kubernetes local y puertos publicados
├── k8s/
│   ├── halyard.yaml            → Halyard (instalador de Spinnaker) dentro del clúster
│   ├── minio.yaml              → almacenamiento S3 para Front50
│   └── exponer-ui.yaml         → Deck en :9900 y Gate en :8084
└── pipelines/
    ├── entrega-continua.json   → pipeline principal (pipeline como código)
    ├── rollback-produccion.json→ deshace el último despliegue de producción
    ├── aplicacion.json         → aplicación "smartstock"
    └── generar-pipelines.js    → genera los JSON anteriores
Jenkinsfile                     → nueva etapa "Publicar imágenes · Spinnaker"
```

## 2. Componentes de Spinnaker que se instalan

| Microservicio | Qué hace | Lo ves en la demo cuando… |
|---|---|---|
| **Deck** | Interfaz web | Abres http://localhost:9900 |
| **Gate** | API (puerta de entrada) | `cargar-pipelines.ps1` crea los pipelines |
| **Orca** | Orquesta los pipelines y sus etapas | Avanzan las etapas |
| **Clouddriver** | Habla con Kubernetes (y AWS, GCP, Azure…) | Aparecen los pods en *Clusters* |
| **Front50** | Guarda aplicaciones y pipelines (en MinIO) | Los pipelines siguen ahí al reiniciar |
| **Igor** | Integración con CI: vigila Jenkins | Un build de Jenkins dispara el pipeline |
| **Echo** | Eventos, triggers y notificaciones | Llega el evento del trigger |
| **Rosco** | "Bakery": hornea imágenes de VM / renderiza Helm | (no se usa en este laboratorio) |
| **Redis** | Colas y caché de Orca/Igor | — |
| **Halyard** | Instalador/configurador (`hal`) | `instalar-spinnaker.ps1` |

---

## 3. Preparación (una sola vez, ~45 min)

### 3.1 Darle memoria a Docker (obligatorio)
Spinnaker son ~10 servicios Java. Crea o edita el archivo `C:\Users\<tu usuario>\.wslconfig`:
```ini
[wsl2]
memory=12GB
processors=8
```
Luego en PowerShell: `wsl --shutdown`, y vuelve a abrir Docker Desktop. Verifica con:
```powershell
docker info --format "{{.MemTotal}}"     # debe mostrar ~12 000 000 000
```

### 3.2 Instalar kind (kubectl ya está instalado)
```powershell
winget install Kubernetes.kind
```
Cierra y abre la terminal, y prueba `kind version`.

### 3.3 Integrar esta rama en develop
Jenkins usa el `Jenkinsfile` de cada rama, y el trigger de Spinnaker vigila `develop`. Haz un PR `develop ← feature/spinnaker` en GitHub y **Merge** (Create a merge commit), igual que hiciste con CircleCI.

### 3.4 Levantar Jenkins (CI)
Sigue [INSTRUCTIVO.md](../INSTRUCTIVO.md) sección 2. En resumen:
```powershell
cd pipeline-smartstock\infra
copy .env.example .env        # completar JENKINS_ADMIN_PASSWORD, GITHUB_TOKEN (y SONAR_TOKEN luego)
docker compose up -d --build
cd ..\..
```
Jenkins queda en http://localhost:8081.

### 3.5 Instalar Spinnaker (CD)
Desde la raíz del repo:
```powershell
powershell -ExecutionPolicy Bypass -File pipeline-smartstock\spinnaker\instalar-spinnaker.ps1
```
Tarda **15–25 minutos** la primera vez (descarga ~10 imágenes). Al final muestra **Spinnaker listo**. Si algo se corta, **vuelve a ejecutarlo**: reutiliza lo que ya existe.

Comprueba:
- http://localhost:9900 → Deck → **Applications → smartstock → Pipelines**: aparecen *Entrega continua* y *Rollback producción*.
- `kubectl --context kind-spinnaker -n spinnaker get pods` → todos `Running`.

### 3.6 Primer despliegue de prueba (sin Jenkins)
```powershell
powershell -ExecutionPolicy Bypass -File pipeline-smartstock\spinnaker\publicar-imagenes.ps1 -Tag v1 -Desplegar
```
En Deck se ve el pipeline corriendo. Cuando llegue a **¿Promover a producción?**, pulsa **Continue**. Al terminar:
- Staging: http://localhost:8091
- Producción: http://localhost:8092

Si esto funciona, el laboratorio está listo para la demo.

---

## 4. Integración Jenkins → Spinnaker

1. En `develop` (o `main`, `release/*`, `hotfix/*`), Jenkins corre el CI y luego la etapa **Publicar imágenes · Spinnaker**:
   - `docker push localhost:5001/smartstock-backend:<rama>-<commit>` (y frontend).
   - Archiva `spinnaker.properties`:
     ```properties
     IMAGE_TAG=develop-a1b2c3d
     BACKEND_TAG=develop-a1b2c3d
     FRONTEND_TAG=latest      # si el frontend no cambió
     ```
2. **Igor** consulta Jenkins cada minuto. Cuando termina un build exitoso de `smartstock-analytics/develop`, dispara el pipeline.
3. La etapa **Versión a desplegar** lee `trigger.properties['BACKEND_TAG']` y todos los manifiestos usan `${BACKEND_TAG}`.

> Si Jenkins se reinicia, cambia su IP: ejecuta `instalar-spinnaker.ps1 -SoloJenkins`.

## 5. Apagar y encender

- **Apagar:** cierra Docker Desktop. El clúster kind y el registro se detienen.
- **Encender:** abre Docker Desktop y espera 3–5 min a que los pods vuelvan (`kubectl --context kind-spinnaker -n spinnaker get pods`). Luego ejecuta `instalar-spinnaker.ps1 -SoloJenkins`.
- **Borrar todo:** `instalar-spinnaker.ps1 -Borrar`.

## 6. Problemas frecuentes

| Síntoma | Causa / solución |
|---|---|
| Pods `Pending` | Falta memoria: paso 3.1 |
| `hal deploy apply` falla con la versión | Ejecuta con `-Version 1.35.5` (u otra de `kubectl --context kind-spinnaker -n spinnaker exec deploy/halyard -- hal version list`) |
| Deck abre pero queda en blanco o dice *"Gate unreachable"* | Gate aún está arrancando; espera 2 min y recarga |
| La etapa *Deploy* queda en `ErrImagePull` | No hay imagen con esa etiqueta en `localhost:5001`: ejecuta `publicar-imagenes.ps1` |
| El build de Jenkins no dispara Spinnaker | `instalar-spinnaker.ps1 -SoloJenkins`. En Deck → *Configure* del pipeline, revisa que el trigger muestre el job `smartstock-analytics/job/develop` |
| Puerto 8084 o 9900 ocupado | Cierra lo que lo use o edita `kind-spinnaker.yaml` y `exponer-ui.yaml` |
