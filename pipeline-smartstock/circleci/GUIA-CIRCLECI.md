# Pipeline CI/CD en CircleCI — SmartStock Analytics

Traslado del pipeline de Jenkins (`Jenkinsfile` + Shared Library) a CircleCI, con múltiples jobs y workflows, las cuatro estrategias de optimización y notificaciones por estado.

---

## 1. Archivos

```
.circleci/
├── config.yml                  → workflow "setup": detecta cambios y continúa el pipeline
├── continue_config.yml         → pipeline real: executors, commands, jobs y workflows
└── scripts/
    └── detectar-cambios.sh     → ejecución selectiva (equivalente a detectChanges.groovy)

k8s/
├── namespace.yaml              → namespace "smartstock"
├── backend.yaml                → Deployment (2 réplicas, probes /api/health) + Service ClusterIP
├── frontend.yaml               → Deployment (2 réplicas, nginx) + Service NodePort 30080
├── smoke-test.sh               → PRUEBA DE HUMO del despliegue (réplicas, /api/health, SPA, DNS interno)
└── desplegar-local.ps1         → mismo despliegue en tu PC con kind (para la demo en vivo)
```

## 2. Arquitectura

```
                      ┌────────────────────────────┐
   push a GitHub ───► │ workflow: setup            │
                      │  └ detectar-cambios        │  git diff vs develop / rama protegida
                      └─────────────┬──────────────┘
                                    │ run-backend / run-frontend
                ┌───────────────────┴───────────────────┐
                ▼                                       ▼
   workflow: backend                        workflow: frontend
   deps ─┬─ lint ─────────┐                 deps ─┬─ lint ────────────────┐
         └─ jest ─ sonar ─┤                       ├─ vitest ─ sonar ──────┤
   audit ─────────────────┤                       └─ bundle ──┬───────────┤
                          ├─ ci-ok (notif.)       audit ──────┼───────────┼─ ci-ok (notif.)
                          │   └─ deploy-kubernetes ☸            │           │   └─ deploy-kubernetes ☸
                          └─ docker *             e2e cypress *┘  docker * ┘
                              ├─ deploy staging (develop)            ├─ deploy staging (develop)
                              └─ aviso → aprobación → deploy prod    └─ aviso → aprobación → deploy prod
                                         (main)                                 (main)
   * solo main, develop, release/*, hotfix/*
   ☸ en todas las ramas, solo si el CI del módulo pasó (si cambian ambos, despliega el workflow backend)
```

### Despliegue en Kubernetes (job `deploy-kubernetes-*`)

Corre en una VM de CircleCI (`machine: ubuntu-2204`) y hace, en orden:

1. Instala `kind` y `kubectl`.
2. Crea un clúster Kubernetes efímero (`kind create cluster`).
3. `docker build` de backend y frontend → `kind load docker-image` (las imágenes entran al clúster sin registro).
4. `kubectl apply -f k8s/` → `rollout status` (espera a que las 2 réplicas de cada Deployment estén *Ready*).
5. **`k8s/smoke-test.sh`**: si algo falla, el job queda en rojo y llega la notificación de fallo.
6. Guarda `kubectl get all`, `describe` y logs como **Artifacts → kubernetes/** (evidencia para el informe).

Para un clúster real (EKS, GKE, AKS) solo cambiarían los pasos 1–3: autenticarse en la nube, hacer `docker push` al registro y `kubectl apply` con el kubeconfig guardado en un Context de CircleCI.

## 3. Equivalencia Jenkins → CircleCI

| Jenkins | CircleCI |
|---|---|
| `Jenkinsfile` (un pipeline con stages) | `continue_config.yml` (3 workflows con jobs) |
| `stage('Preparación')` + `detectChanges.groovy` | workflow `setup` + `detectar-cambios.sh` + API de continuación |
| `when { expression { env.BACKEND_CHANGED } }` | `when: << pipeline.parameters.run-backend >>` a nivel de workflow |
| `when { branch 'develop' }` / `isProtectedBranch()` | `filters: branches: only:` y el command `solo-ramas-protegidas-o-pr` |
| `parallel { ... }` | jobs sin dependencia entre sí (y workflows en paralelo) |
| Shared Library `vars/*.groovy` | `commands:` y jobs parametrizados (`modulo: backend/frontend`) |
| `agent { docker { image NODE_IMAGE } }` | `executors:` (`node`, `node-navegador`, `base`) |
| `npmInstallCached.groovy` (tar.gz en JENKINS_HOME) | `restore_cache` / `save_cache` con `checksum` de `package-lock.json` |
| `reuseNode true` (mismo workspace) | `persist_to_workspace` / `attach_workspace` |
| `junit` / `archiveArtifacts` | `store_test_results` / `store_artifacts` |
| `waitForQualityGate` | `-Dsonar.qualitygate.wait=true` |
| `input message: '¿Desplegar...?'` | job `type: approval` |
| `catchError(buildResult: 'UNSTABLE')` | no existe UNSTABLE: el audit se guarda como artefacto |
| `notifyChat.groovy` en `post { success/failure }` | command `notificar` con `when: on_fail / on_success` |
| `githubStatus.groovy` | nativo: CircleCI publica el estado en GitHub automáticamente |

## 4. Configuración en CircleCI (una sola vez)

1. Entrar a https://app.circleci.com con la cuenta de GitHub.
2. **Projects → Set Up Project** sobre `smartstock-analytics` → elegir la rama `feature/circleci` (usa el `.circleci/config.yml` existente).
3. **Project Settings → Advanced** → activar **"Enable dynamic config using setup workflows"**. Sin esto el workflow `setup` falla.
4. **Project Settings → Environment Variables** (todas opcionales; si no existen, el paso se omite o se simula):

| Variable | Para qué |
|---|---|
| `NTFY_TOPIC` | Tema de ntfy.sh para las notificaciones (por defecto `smartstock-ci-ce91074939`) |
| `DISCORD_WEBHOOK` | Notificaciones también a Discord (Canal → Integraciones → Webhooks → Copiar URL) |
| `SONAR_TOKEN` | Token de SonarCloud (My Account → Security) |
| `SONAR_ORGANIZATION` | Clave de la organización en SonarCloud |
| `SONAR_PROJECT_PREFIX` | Prefijo de los proyectos; se crean `<prefijo>-backend` y `<prefijo>-frontend` |
| `SONAR_HOST_URL` | Solo si se usa un SonarQube propio (por defecto `https://sonarcloud.io`) |
| `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN` | Publicar imágenes y reutilizar capas desde el registro |
| `DEPLOY_HOOK_STAGING_BACKEND`, `DEPLOY_HOOK_STAGING_FRONTEND` | Deploy hooks de Render/Railway (staging) |
| `DEPLOY_HOOK_PRODUCTION_BACKEND`, `DEPLOY_HOOK_PRODUCTION_FRONTEND` | Deploy hooks de producción |

> **SonarCloud:** en https://sonarcloud.io → *Analyze new project* → crear manualmente los proyectos `<prefijo>-backend` y `<prefijo>-frontend` y, en cada uno, **Administration → Analysis Method → desactivar "Automatic Analysis"** (si no, rechaza el análisis desde CI).

## 5. Notificaciones

El command `notificar` publica cada aviso en **ntfy.sh** (notificaciones push, sin cuenta) y, si existe `DISCORD_WEBHOOK`, también en Discord.

- **Ver los avisos:** abrir https://ntfy.sh/smartstock-ci-ce91074939 en el navegador, o instalar la app **ntfy** (Android/iOS) → *Subscribe to topic* → `smartstock-ci-ce91074939`.
- Cada aviso trae el estado, la rama, el número de build y un enlace al workflow en CircleCI; los fallos llegan con prioridad máxima.

| Estado | Cuándo se envía | Job |
|---|---|---|
| ❌ Fallo | Cualquier job falla (`when: on_fail`) | todos |
| ✅ CI exitoso | Lint + audit + pruebas + Sonar del módulo pasaron | `ci-ok-<modulo>` |
| ⏸️ Aprobación pendiente | Antes del despliegue a producción (`main`) | `aviso-aprobacion-<modulo>` |
| 🚀 Despliegue | Al terminar un deploy a staging o producción | `deploy-*` |

Además, CircleCI envía **correo** por defecto cuando un pipeline falla (User Settings → Notifications).

## 6. Qué corre en cada rama

| Rama | Qué se ejecuta |
|---|---|
| `feature/*` | Solo módulos modificados: deps, ESLint, npm audit, pruebas, bundle y **despliegue en Kubernetes (kind)**. Sonar se omite (salvo con PR abierto) |
| PR → `develop` | Lo anterior + SonarCloud con Quality Gate |
| `develop` | Todo + imágenes Docker + Cypress E2E + deploy a staging |
| `release/*`, `hotfix/*` | Todo, sin deploy |
| `main` | Todo + aprobación manual + deploy a producción |

## 7. Corridas para el informe comparativo

Hacer las mismas corridas en Jenkins y en CircleCI y anotar los tiempos:

| # | Escenario | Cómo provocarlo | Qué demuestra |
|---|---|---|---|
| 1 | Primera ejecución (sin caché) | Primer push de la rama | Tiempo en frío, *cache MISS* |
| 2 | Re-ejecución (con caché) | CircleCI: **Rerun workflow from start** · Jenkins: **Build Now** | *Cache HIT* de node_modules, Cypress y sonar-scanner |
| 3 | Cambio solo en backend | `feature/*` tocando un archivo de `backend/` | Ejecución selectiva: workflow frontend no corre |
| 4 | Cambio solo en frontend | `feature/*` tocando un archivo de `frontend/` | Ejecución selectiva inversa |
| 5 | PR a develop | Abrir PR en GitHub | Sonar + Quality Gate |
| 6 | Merge a develop | Merge del PR | Pipeline completo + deploy staging |
| 7 | Merge a main | PR develop → main | Aprobación manual + deploy prod |
| 8 | Fallo provocado | Romper un test en una `feature/*` | Notificación de fallo |

**Dónde ver los tiempos en CircleCI:** cada workflow muestra su duración; en cada job, cada step muestra su tiempo (ideal para comparar *restore_cache* vs `npm ci`). **Insights** del proyecto muestra duración promedio y tasa de éxito.

## 8. Capturas sugeridas

1. Vista del pipeline con los workflows `setup`, `backend` y `frontend`.
2. Grafo de jobs de un workflow (paralelismo).
3. Step "npm ci" en *Cache MISS* vs *Cache HIT*.
4. Log de `detectar-cambios` en modo SELECTIVO y el pipeline sin el workflow frontend.
5. Pestaña **Tests** (resultados JUnit) y **Artifacts** (cobertura, dist, videos de Cypress).
6. Job de aprobación en `main` esperando el clic.
7. Mensajes en Discord de cada estado.
8. Estado (check) del commit en GitHub.
9. Insights con la duración promedio.
