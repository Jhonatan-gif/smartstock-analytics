# Demostración — Pipeline de entrega continua con CircleCI

Qué se demuestra: **Git → CircleCI → Docker → Kubernetes**, con pruebas automáticas que bloquean el despliegue cuando algo falla.

| # | Prueba | Disparador | Resultado esperado | Espera |
|---|---|---|---|---|
| 1 | Pipeline completo hasta Kubernetes | push de `feature/circleci` | Todo en verde; `deploy-kubernetes-backend` pasa la prueba de humo | ~6–8 min |
| 2 | Ejecución selectiva | push de `feature/cci-demo-backend` | Solo corre el workflow **backend** (+ Kubernetes) | ~5 min |
| 3 | El error bloquea el despliegue | push de `feature/cci-demo-error` | `lint-backend` en rojo; **Kubernetes no se ejecuta** | ~1 min |
| 4 | (Opcional) Despliegue en vivo en tu PC | `k8s\desplegar-local.ps1` | Pods corriendo y la app en http://localhost:8080 | ~3 min |

> La prueba 1 se hace **antes** de la clase (deja la corrida verde lista para mostrarla). Las pruebas 2 y 3 se pueden hacer en vivo.

---

## Preparación (una sola vez, el día anterior)

### A. Subir el código
```powershell
cd C:\Users\JT-DEV\Documents\Proyectos\smartstock-analytics
git push -u origin feature/circleci
```

### B. Conectar CircleCI
1. Entrar a https://app.circleci.com → **Log in with GitHub**.
2. **Projects** → `smartstock-analytics` → **Set Up Project** → opción *"Fastest: use the .circleci/config.yml in my repo"* → rama `feature/circleci`.
3. **Project Settings → Advanced** → activar **"Enable dynamic config using setup workflows"**. (Sin esto el primer workflow falla con error de *setup*.)
4. (Opcional) **Project Settings → Environment Variables** → `DISCORD_WEBHOOK` para que lleguen las notificaciones. Las demás variables se pueden dejar vacías: Sonar se omite y el deploy de staging/producción se simula.
5. Volver a **Pipelines** → **Trigger Pipeline** sobre `feature/circleci` (o hacer un push vacío: `git commit --allow-empty -m "ci: disparar CircleCI"; git push`).

**Esta es la prueba 1.** Debes ver:
- Workflow `setup` → job `detectar-cambios` (modo **COMPLETO**, porque cambió `.circleci/`).
- Workflows `backend` y `frontend` corriendo **en paralelo**.
- `deploy-kubernetes-backend` en verde y `deploy-kubernetes-frontend` "omitido" (el backend despliega ambos).

### C. Integrar en develop (necesario para la prueba 2)
La ejecución selectiva compara contra `develop`, así que `develop` debe tener ya los archivos de CircleCI:

GitHub → **Pull requests → New** → base `develop` ← compare `feature/circleci` → **Create** → **Merge pull request** (merge normal, *no* squash).

---

## Durante la presentación

Deja abiertas: CircleCI (Pipelines del proyecto), GitHub (el repo) y, si configuraste, Discord.

### Prueba 1 — Mostrar la corrida completa (ya hecha)
Abrir la corrida de `feature/circleci` y mostrar:
1. El **grafo del workflow**: lint, audit y pruebas en paralelo; el despliegue al final.
2. Job `deploy-kubernetes-backend` → expandir los steps:
   - *Crear clúster Kubernetes (kind)*
   - *kubectl apply (desplegar)* y *Esperar rollout*
   - **Prueba de humo**: aquí se ve
     ```
     ✅ backend: 2/2 réplicas listas
     ✅ frontend: 2/2 réplicas listas
     ✅ backend sano
     ✅ frontend entrega la SPA
     ✅ el pod ... llega al backend por DNS del clúster
     PRUEBA DE HUMO: OK ✅
     ```
3. Pestaña **Artifacts → kubernetes/get-all.txt**: los pods, deployments y services creados.
4. Pestaña **Tests** de `jest-backend`: los 29 tests JUnit.
5. En GitHub, el **check verde** de CircleCI junto al commit.

**Decir:** "Cada push construye las imágenes Docker, las despliega en un clúster Kubernetes y verifica con una prueba de humo que la aplicación responde. Si la prueba falla, el pipeline queda en rojo."

### Prueba 2 — Ejecución selectiva
```powershell
git checkout feature/cci-demo-backend
git log --oneline -1        # solo cambia backend/src/server.js
git push -u origin feature/cci-demo-backend
```
En CircleCI → job `detectar-cambios`: modo **SELECTIVO**, `backend: se ejecuta`, `frontend: sin cambios, se omite`. Solo aparece el workflow **backend**.

**Decir:** "Como solo cambió el backend, CircleCI no gasta tiempo ni créditos en el frontend."

### Prueba 3 — Un error bloquea el despliegue
```powershell
git checkout feature/cci-demo-error
git log --oneline -1        # introduce una variable sin usar (error de ESLint)
git push -u origin feature/cci-demo-error
```
En ~1 minuto: `lint-backend` en **rojo** ❌, `ci-ok-backend` y **`deploy-kubernetes-backend` no se ejecutan** (quedan *Blocked/Not run*). En GitHub aparece la ✖ roja y, si hay Discord, llega "❌ Falló el job lint-backend".

**Decir:** "Esto es lo central de la entrega continua: solo llega a Kubernetes código que pasó todas las verificaciones."

### Prueba 4 (opcional) — Despliegue en vivo en tu PC
Requiere Docker Desktop encendido y, una vez: `winget install Kubernetes.kind` y `winget install Kubernetes.kubectl`.
```powershell
git checkout feature/circleci
powershell -ExecutionPolicy Bypass -File k8s\desplegar-local.ps1
kubectl -n smartstock get pods            # 4 pods Running
kubectl -n smartstock port-forward svc/frontend 8080:80
```
Abrir http://localhost:8080 (la pantalla de login de SmartStock).

Extra para impresionar (en otra terminal): borrar un pod y ver cómo Kubernetes lo recrea solo.
```powershell
kubectl -n smartstock delete pod -l app=smartstock-backend --wait=false
kubectl -n smartstock get pods -w
```
Al terminar: `powershell -ExecutionPolicy Bypass -File k8s\desplegar-local.ps1 -Borrar`

---

## Después de la demo
```powershell
git checkout feature/circleci
git push origin --delete feature/cci-demo-backend feature/cci-demo-error
```

## Si algo sale mal
| Síntoma | Solución |
|---|---|
| `setup` falla con *"setup workflows are not enabled"* | Paso B.3 |
| La prueba 2 corre en modo COMPLETO | Falta el paso C (merge a develop), o se hizo *squash* |
| `deploy-kubernetes` falla en *Crear clúster* | Rerun del job (fallo de red al bajar la imagen de kind) |
| No llegan mensajes a Discord | Falta `DISCORD_WEBHOOK` (el pipeline igual funciona) |
| Las pruebas de frontend fallan en tu PC pero no en CircleCI | Tu PC tiene Node 26; CircleCI usa Node 20. No afecta la demo |
