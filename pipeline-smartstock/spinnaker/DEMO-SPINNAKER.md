# Demostración — Entrega continua con Spinnaker

Grupo 4 · Spinnaker. Qué se demuestra: **GitHub → Jenkins (CI) → Docker → Spinnaker (CD) → Kubernetes**, con staging, prueba de humo, aprobación manual y rollback.

| # | Prueba | Disparador | Resultado esperado | Tiempo |
|---|---|---|---|---|
| 0 | Recorrido por Spinnaker | — | Aplicación, pipeline y clústeres en Deck | 2 min |
| 1 | Jenkins dispara Spinnaker | merge de `feature/spinnaker-demo-v2` a `develop` | v2 en staging, prueba de humo OK, espera aprobación | ~6–8 min |
| 2 | Aprobación manual | **Continue** en Deck | v2 en producción (http://localhost:8092) | ~1 min |
| 3 | Rollback | pipeline *Rollback producción* | Producción vuelve a v1 sin rehacer el build | ~1 min |
| 4 | (Alternativa) Rechazo | **Stop** en la aprobación | Producción no cambia | — |

> **Plan B:** si Jenkins falla o tarda, la prueba 1 se hace con
> `powershell -ExecutionPolicy Bypass -File pipeline-smartstock\spinnaker\publicar-imagenes.ps1 -Tag v2 -Desplegar`
> (desde la rama `feature/spinnaker-demo-v2`). Spinnaker hace exactamente lo mismo.

---

## Antes de la clase (30 min antes)

1. Abrir **Docker Desktop** y esperar a que los pods estén listos:
   ```powershell
   kubectl --context kind-spinnaker -n spinnaker get pods      # todos Running
   powershell -ExecutionPolicy Bypass -File pipeline-smartstock\spinnaker\instalar-spinnaker.ps1 -SoloJenkins
   ```
2. Dejar **v1 en producción**, para que luego se vea el cambio y el rollback. Desde `feature/spinnaker` ejecuta `publicar-imagenes.ps1 -Tag v1 -Desplegar` y aprueba con **Continue**.
3. Pestañas abiertas:
   - Deck: http://localhost:9900/#/applications/smartstock/executions
   - Jenkins: http://localhost:8081/job/smartstock-analytics/
   - Staging: http://localhost:8091 · Producción: http://localhost:8092
   - GitHub: el repositorio

---

## Prueba 0 — Recorrido (sin esperas)

En Deck:
- **Pipelines → Entrega continua → Configure**: mostrar el grafo de etapas y el **trigger Jenkins** (`jenkins-local`, job `smartstock-analytics/job/develop`, archivo `spinnaker.properties`).
- **Clusters**: los Deployments `backend` y `frontend` en `smartstock-staging` y `smartstock-prod`, cada uno con 2 pods.
- En el repo: [`pipelines/entrega-continua.json`](pipelines/entrega-continua.json). *"El pipeline también es código: se versiona en Git y se carga con la API."*

## Prueba 1 — Un cambio llega solo a staging

La rama `feature/spinnaker-demo-v2` cambia el subtítulo del login a *"… · v2 desplegada con Spinnaker"*.

```powershell
git push -u origin feature/spinnaker-demo-v2
```
En GitHub: **Pull request** `develop ← feature/spinnaker-demo-v2` → **Merge** (Create a merge commit).

En Jenkins → **Scan Repository Now** → build de `develop`. Explicar el CI mientras corre (lint, pruebas, Sonar, Docker). Al final, la etapa **Publicar imágenes · Spinnaker** muestra `spinnaker.properties`.

En Deck, en ≤ 1 minuto aparece una ejecución **disparada por Jenkins**:
1. **Versión a desplegar**: la etiqueta `develop-xxxxxxx` que publicó Jenkins.
2. **Deploy a staging**: rolling update, 2 réplicas.
3. **Prueba de humo · staging**: abrir la etapa → *Run Job* → logs:
   ```
   GET /api/health -> {"success":true,...}
   OK backend sano
   OK frontend entrega la SPA
   PRUEBA DE HUMO: OK
   ```
4. **¿Promover a producción?** queda esperando.

Mostrar http://localhost:8091 (staging, **v2**) y http://localhost:8092 (producción, todavía **v1**).

## Prueba 2 — Aprobación manual

En Deck → **Continue**. Spinnaker despliega en producción y corre otra prueba de humo. Recargar http://localhost:8092: ahora muestra **v2**.

*"Nadie ejecutó kubectl: Spinnaker desplegó en dos entornos y solo pidió una aprobación humana para producción."*

## Prueba 3 — Rollback

Deck → **Pipelines → Rollback producción → Start Manual Execution**. En segundos http://localhost:8092 vuelve a **v1**.

En **Clusters** → `smartstock-prod` → `deployment backend`: se ven las revisiones (ReplicaSets). Spinnaker volvió a la anterior **sin compilar nada de nuevo**.

## Prueba 4 (alternativa) — Rechazar

Si sobra tiempo: lanza otra ejecución (`publicar-imagenes.ps1 -Tag v3 -Desplegar`) y en la aprobación pulsa **Stop**. El pipeline termina en rojo (*Terminal*) y producción **no cambia**.

---

## Después de la demo
```powershell
git checkout feature/spinnaker
git push origin --delete feature/spinnaker-demo-v2
```
