# Despliegue GitOps con Argo CD y Kubernetes

**Autor:** Jhonatan Tipan · **Tarea individual:** Automatización de la configuración continua – Argo CD
**Repositorio:** https://github.com/Jhonatan-gif/smartstock-analytics/tree/feature/argocd-gitops/argocd-gitops

La API de SmartStock (Node.js/Express) se despliega en Kubernetes con **Argo CD**. El repositorio Git es la **fuente de verdad**: Argo CD vigila la carpeta [`manifests/`](manifests/) y aplica solo cualquier cambio que se suba (Automated Sync con `prune` y `selfHeal`).

```
 git push ──► GitHub (rama feature/argocd-gitops, carpeta argocd-gitops/manifests)
                │  Argo CD revisa el repo cada 30 s
                ▼
           Argo CD ──sync──► Kubernetes (namespace smartstock)
                               ├─ Deployment smartstock-api  (2 réplicas, requests/limits)
                               ├─ Service    smartstock-api  (NodePort 30081 → localhost:8095)
                               └─ HPA        smartstock-api  (2–5 réplicas, CPU 50 %)
                                                ▲ métricas de Metrics Server
```

## Archivos

| Archivo | Qué configura |
|---|---|
| [`manifests/deployment.yml`](manifests/deployment.yml) | 2 réplicas, labels/selector `app: smartstock-api`, `requests` 100m/64Mi y `limits` 250m/256Mi, puerto 3001 |
| [`manifests/service.yml`](manifests/service.yml) | `NodePort` 30081; `port` 80 → `targetPort` 3001 (`http`); selector `app: smartstock-api` |
| [`manifests/hpa.yml`](manifests/hpa.yml) | `autoscaling/v2`, mínimo 2, máximo 5, CPU objetivo 50 %, asociado al Deployment |
| [`argocd/application.yaml`](argocd/application.yaml) | Aplicación de Argo CD: repo, rama, ruta `argocd-gitops/manifests`, Automated Sync |
| [`argocd/argocd-ui-nodeport.yaml`](argocd/argocd-ui-nodeport.yaml) | Publica la interfaz de Argo CD en `localhost:8096` |
| [`kind-argocd.yaml`](kind-argocd.yaml) | Clúster local y puertos 8095 (app) y 8096 (Argo CD) |
| [`instalar.ps1`](instalar.ps1) | Instala todo: clúster, Metrics Server, Argo CD v3.6.2 y la aplicación |
| [`demo.ps1`](demo.ps1) | Demostración paso a paso para las capturas |

**Detalle importante:** el HPA cambia `spec.replicas` del Deployment. Para que Argo CD no lo "corrija" de vuelta a 2, la aplicación tiene `ignoreDifferences` sobre `/spec/replicas` y la opción `RespectIgnoreDifferences=true`.

## Cómo ejecutarlo

**Requisitos (una vez):** Docker Desktop, kind y kubectl.
```powershell
winget install Kubernetes.kind
winget install Kubernetes.kubectl
```

1. Abre **Docker Desktop** y espera a que diga *Engine running*.
2. En PowerShell, desde la raíz del repositorio y en esta rama:
   ```powershell
   git checkout feature/argocd-gitops
   powershell -ExecutionPolicy Bypass -File argocd-gitops\instalar.ps1
   ```
   Tarda 5–8 minutos. Al final muestra la contraseña de `admin` de Argo CD.
3. Abre **Argo CD** en http://localhost:8096. Se ve sin iniciar sesión; para sincronizar o borrar, entra con `admin` y la contraseña del paso 2. La aplicación responde en http://localhost:8095/api/health.
4. Ejecuta la **demostración**, que se detiene en cada paso para tomar la captura:
   ```powershell
   powershell -ExecutionPolicy Bypass -File argocd-gitops\demo.ps1
   ```
   El paso 5 hace un commit y un `git push` que cambia la versión (1.0 ↔ 2.0) en `deployment.yml`. Para omitirlo: `demo.ps1 -SinCambioGit`.
5. Para borrar todo: `instalar.ps1 -Borrar`.

**Si la creación del clúster falla** con *"could not find a log line ... Multi-User System"*, hay demasiados clústeres kind encendidos. Detén los otros (`docker stop <nombre>-control-plane`) y vuelve a ejecutar.

### Probar el GitOps a mano
1. Edita `argocd-gitops/manifests/deployment.yml`, por ejemplo cambia `APP_VERSION` y la etiqueta `version`.
2. `git commit -am "cambio" && git push`.
3. En ≤ 30 s Argo CD muestra el nuevo commit y crea los pods nuevos; no se ejecuta `kubectl apply`.

## Evidencias (ejecución del 10/12/2026)

| | |
|---|---|
| ![Argo CD: aplicación Healthy y Synced](capturas/01-argocd-aplicaciones.png) | ![Árbol de recursos en Argo CD](capturas/02-argocd-arbol-recursos.png) |

| Paso | Captura |
|---|---|
| Aplicación en Argo CD (repo, rama, ruta, Automated Sync) | [03-terminal-argocd-app.png](capturas/03-terminal-argocd-app.png) |
| Aplicación accesible por el NodePort | [04-app-navegador.png](capturas/04-app-navegador.png) · [06-terminal-acceso.png](capturas/06-terminal-acceso.png) |
| Deployment, ReplicaSet, pods, Service y HPA | [05-terminal-recursos.png](capturas/05-terminal-recursos.png) |
| HPA sube de 2 a 5 réplicas con carga (CPU 240 %) | [07-terminal-hpa-sube.png](capturas/07-terminal-hpa-sube.png) |
| HPA vuelve a 2 sin carga | [08-terminal-hpa-baja.png](capturas/08-terminal-hpa-baja.png) |
| Commit en GitHub → Argo CD sincroniza la versión 2.0 | [09-terminal-gitops-commit.png](capturas/09-terminal-gitops-commit.png) |
| Self-heal: Service borrado a mano y recreado | [10-terminal-self-heal.png](capturas/10-terminal-self-heal.png) |
