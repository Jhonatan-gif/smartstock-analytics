# Taller Argo Rollouts: despliegue progresivo Canary y Blue-Green

**Autor:** Jhonatan Tipan · **Tarea individual:** Taller Argo Rollouts
**Repositorio:** https://github.com/Jhonatan-gif/smartstock-analytics/tree/feature/argo-rollouts/argo-rollouts

Se libera una versión nueva sin afectar de golpe a los usuarios, con un recurso **Rollout** de Argo Rollouts en lugar de un Deployment. La app es `argoproj/rollouts-demo`: su página pinta un cuadrado por petición con el color de la versión que respondió, así se ve el reparto del tráfico.

| Versión | Imagen | Color |
|---|---|---|
| v1 | `argoproj/rollouts-demo:blue` | azul |
| v2 | `argoproj/rollouts-demo:yellow` | amarillo |
| v3 (simula un problema) | `argoproj/rollouts-demo:bad-red` | rojo, con errores |

## Estrategias configuradas

**Canary** ([`manifests/canary/rollout.yml`](manifests/canary/rollout.yml)): 5 réplicas, así cada 20 % es 1 pod.

```
20 % ─► pausa manual ─► 40 % ─► pausa 60 s ─► 60 % ─► pausa 60 s ─► 80 % ─► pausa manual ─► 100 %
```

- Incrementos de **20 %** (`setWeight`).
- **Pausas** entre cada etapa: dos **sin tiempo** (`pause: {}`) que esperan la **promoción manual**, y dos de **60 s** para validar.
- **Rollback**: `abort` devuelve el 100 % del tráfico a la versión estable al instante.

**Blue-Green** ([`manifests/bluegreen/rollout.yml`](manifests/bluegreen/rollout.yml)): la versión nueva se levanta completa detrás del Service **preview** (`localhost:8099`) mientras los usuarios siguen en **active** (`localhost:8098`). Con `autoPromotionEnabled: false` el cambio espera una **promoción manual**; la versión anterior se mantiene 60 s (`scaleDownDelaySeconds`) por si hay que volver.

## Archivos

| Archivo | Qué hace |
|---|---|
| `manifests/canary/rollout.yml`, `service.yml` | Rollout canary y su Service interno |
| `manifests/canary/web.yml` | nginx delante de la app canary (`localhost:8097`): abre una conexión nueva por petición para que el navegador muestre la mezcla real de versiones |
| `manifests/bluegreen/rollout.yml`, `services.yml` | Rollout blue-green y sus Services active / preview |
| `infra/kind-rollouts.yaml`, `infra/dashboard-nodeport.yaml` | Clúster local y dashboard en `localhost:8100` |
| `instalar.ps1` | Crea el clúster e instala Argo Rollouts v1.10.2, el dashboard y las apps en v1 |
| `control.ps1` | Cambiar versión, promover, abortar, ver estado y medir tráfico |
| `demo.ps1` | Demostración completa paso a paso (10 capturas) |

## Cómo ejecutarlo

**Requisitos:** Docker Desktop, kind y kubectl (`winget install Kubernetes.kind` y `winget install Kubernetes.kubectl`).

1. Abre **Docker Desktop** y espera a *Engine running*.
2. Desde la raíz del repositorio:
   ```powershell
   git checkout feature/argo-rollouts
   powershell -ExecutionPolicy Bypass -File argo-rollouts\instalar.ps1
   ```
   Si hay otros clústeres kind encendidos, el script los detiene (no los borra; `docker start <nombre>-control-plane` los reactiva).
3. Abre el **dashboard** en http://localhost:8100 y la **app canary** en http://localhost:8097.
4. Demostración guiada, que se detiene en cada paso para la captura:
   ```powershell
   powershell -ExecutionPolicy Bypass -File argo-rollouts\demo.ps1
   ```
5. Para borrar todo: `instalar.ps1 -Borrar`.

### Hacerlo a mano en clase

```powershell
$c = 'argo-rollouts\control.ps1'
& $c -Rollout app-canary -Accion version -Imagen yellow    # libera v2: queda en 20 % y en pausa
& $c -Rollout app-canary -Accion trafico                  # 40 peticiones: % de cada versión
& $c -Rollout app-canary -Accion promover                 # promoción manual a la siguiente etapa
& $c -Rollout app-canary -Accion version -Imagen bad-red  # simula un problema
& $c -Rollout app-canary -Accion abortar                  # rollback inmediato a la versión estable
& $c -Rollout app-bluegreen -Accion version -Imagen yellow
& $c -Rollout app-bluegreen -Accion trafico -Servicio preview
& $c -Rollout app-bluegreen -Accion promover
```

Los botones **Promote** y **Abort** del dashboard hacen lo mismo. `control.ps1` reemplaza al plugin `kubectl argo rollouts`: si lo tienes instalado, `kubectl argo rollouts promote app-canary -n rollouts-demo` y `kubectl argo rollouts abort app-canary -n rollouts-demo` son equivalentes.

## Evidencias

Las capturas están en [`capturas/`](capturas/): `ui/` tiene las del dashboard y la app en cada paso, y las de terminal muestran la salida de `demo.ps1`.
