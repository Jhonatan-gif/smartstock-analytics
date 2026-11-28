# Práctica Kubernetes: Deployment y ReplicaSet con Grafana

**Asignatura:** Configuración de cluster (Docker Swarm / Kubernetes) · **Tarea individual**
**Autor:** Jhonatan Tipan
**Repositorio:** https://github.com/Jhonatan-gif/smartstock-analytics/tree/feature/k8s-grafana/kubernetes-grafana

---

## 1. Objetivo

Desplegar en Kubernetes una plataforma distinta a la vista en clase, **Grafana**, aplicando los conceptos de **Deployment** y **ReplicaSet**: réplicas, autorreparación, escalado, actualización sin caída (*rolling update*) y vuelta atrás (*rollback*). También exponer la plataforma para usarla desde el navegador.

## 2. La plataforma: Grafana

**Grafana** es una plataforma open source de **visualización y monitoreo**. Se conecta a fuentes de datos (Prometheus, MySQL, PostgreSQL, Elasticsearch, InfluxDB, Loki…) y muestra la información en dashboards con gráficos, indicadores y alertas.

### Usos
| Uso | Ejemplo |
|---|---|
| **Monitoreo de infraestructura** | CPU, memoria y red de servidores o de un clúster Kubernetes (con Prometheus) |
| **Observabilidad de aplicaciones** | Tiempos de respuesta, errores por minuto, logs (con Loki) y trazas (con Tempo) |
| **Alertas** | Avisar por correo, Slack o Teams cuando un indicador supera un umbral |
| **Indicadores de negocio (KPI)** | Ventas por hora o stock disponible, leídos de una base de datos SQL |
| **IoT y sensores** | Temperatura y humedad en tiempo real (con InfluxDB) |
| **Tableros para operaciones** | Pantallas de NOC/SRE con el estado de todos los servicios |

### ¿Por qué Grafana encaja con un Deployment?
Grafana es **sin estado** si su configuración viene de archivos (*provisioning*): todas las réplicas arrancan iguales, con la misma fuente de datos y el mismo dashboard. Por eso se puede **replicar, escalar y reemplazar pods** libremente, que es justo lo que hace un Deployment.

> Las bases de datos (MongoDB, Elasticsearch, Redis con persistencia) guardan datos en disco y cada réplica tiene identidad propia. Para ellas el recurso adecuado es un **StatefulSet**, no un Deployment.

---

## 3. Conceptos aplicados

| Objeto | Qué es | En esta práctica |
|---|---|---|
| **Pod** | La unidad mínima: uno o más contenedores que comparten red y almacenamiento | Cada instancia de Grafana (`grafana-79c668fb8-xxxxx`) |
| **ReplicaSet** | Controlador que **garantiza que siempre existan N pods** iguales. Si uno muere, crea otro | `grafana-79c668fb8`, con `DESIRED 3` |
| **Deployment** | Controlador de nivel superior que **administra ReplicaSets**: crea uno nuevo por cada versión, hace rolling update, guarda historial y permite rollback | `grafana` |
| **Service** | Dirección estable que reparte el tráfico entre los pods (por label) | `grafana`, NodePort `30300` → `localhost:3030` |
| **ConfigMap** | Configuración no sensible, montada como archivos | Fuente de datos + dashboard de Grafana |
| **Secret** | Datos sensibles | Usuario y contraseña del administrador |

### Relación Deployment → ReplicaSet → Pod
```
 Deployment "grafana"   (estrategia, historial de versiones)
   │  crea y administra
   ├── ReplicaSet grafana-79c668fb8   imagen 11.3.0   DESIRED 3   ← versión activa
   │     ├── Pod grafana-79c668fb8-2txm9
   │     ├── Pod grafana-79c668fb8-4pllm
   │     └── Pod grafana-79c668fb8-ptdz8
   └── ReplicaSet grafana-f5c54bcd5   imagen 11.4.0   DESIRED 0   ← versión anterior/siguiente, guardada
                                        ▲
 Service "grafana" (NodePort 30300) ────┘ envía tráfico a todos los pods con label app=grafana
```

---

## 4. Archivos

```
kubernetes-grafana/
├── kind-grafana.yaml          → clúster local (kind) y puerto 3030 publicado
├── k8s/
│   ├── 00-namespace.yaml      → namespace "grafana"
│   ├── 01-secret.yaml         → credenciales del administrador
│   ├── 02-configmap.yaml      → fuente de datos + dashboard (provisioning)
│   ├── 03-deployment.yaml     → DEPLOYMENT: 3 réplicas, rolling update, probes, recursos
│   └── 04-service.yaml        → SERVICE NodePort (exposición)
├── extra/
│   └── replicaset-solo.yaml   → ReplicaSet sin Deployment (comparación)
├── demo.ps1                   → ejecuta la práctica paso a paso
└── capturas/                  → capturas de pantalla del informe
```

### Puntos clave del Deployment ([03-deployment.yaml](k8s/03-deployment.yaml))
```yaml
spec:
  replicas: 3                  # el ReplicaSet mantiene siempre 3 pods
  revisionHistoryLimit: 5      # ReplicaSets viejos guardados para rollback
  selector:
    matchLabels: { app: grafana }
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxSurge: 1              # máximo 1 pod extra durante la actualización
      maxUnavailable: 0        # nunca menos de 3 disponibles: sin caída
  template:                    # plantilla de los pods
    ...
      containers:
        - image: grafana/grafana:11.3.0
          readinessProbe: { httpGet: { path: /api/health, port: http } }
          livenessProbe:  { httpGet: { path: /api/health, port: http } }
          resources:
            requests: { cpu: 100m, memory: 128Mi }
            limits:   { cpu: 500m, memory: 512Mi }
```

---

## 5. Cómo ejecutarlo

**Requisitos:** Docker Desktop, [kind](https://kind.sigs.k8s.io/) y kubectl.
```powershell
winget install Kubernetes.kind
winget install Kubernetes.kubectl
```

**Ejecución guiada** (desde la raíz del repositorio). Se detiene después de cada paso para tomar la captura:
```powershell
powershell -ExecutionPolicy Bypass -File kubernetes-grafana\demo.ps1
```

Para hacerlo a mano:
```bash
kind create cluster --config kubernetes-grafana/kind-grafana.yaml
kubectl apply -f kubernetes-grafana/k8s
kubectl -n grafana get deployment,replicaset,pods
```

Para abrir Grafana: http://localhost:3030 (usuario `admin`, clave `Kubernetes2026`). Para borrar todo: `demo.ps1 -Borrar`.

---

## 6. Evidencias

> Reemplazar cada 📸 por la captura correspondiente (guardar en `capturas/`). Las salidas mostradas son de una ejecución real.

### 6.1 Configuración: manifiestos aplicados
```
PS> kubectl apply -f kubernetes-grafana\k8s
namespace/grafana created
secret/grafana-admin created
configmap/grafana-config created
deployment.apps/grafana created
service/grafana created
deployment "grafana" successfully rolled out
```
📸 `capturas/01-apply.png`

### 6.2 Deployment → ReplicaSet → Pods
```
NAME                      READY   UP-TO-DATE   AVAILABLE   IMAGES
deployment.apps/grafana   3/3     3            3           grafana/grafana:11.3.0

NAME                                DESIRED   CURRENT   READY
replicaset.apps/grafana-79c668fb8   3         3         3

NAME                          READY   STATUS
pod/grafana-79c668fb8-2txm9   1/1     Running
pod/grafana-79c668fb8-4pllm   1/1     Running
pod/grafana-79c668fb8-ptdz8   1/1     Running

Pod/grafana-79c668fb8-2txm9 --pertenece a--> ReplicaSet/grafana-79c668fb8 --pertenece a--> Deployment/grafana
```
El nombre de cada pod empieza con el de su ReplicaSet, y el `ownerReferences` confirma la cadena de dueños.
📸 `capturas/02-deployment-replicaset-pods.png`

### 6.3 Exposición de la plataforma
```
NAME      TYPE       CLUSTER-IP     PORT(S)          SELECTOR
grafana   NodePort   10.96.127.76   3000:30300/TCP   app=grafana

NAME      ENDPOINTS
grafana   10.244.0.5:3000,10.244.0.6:3000,10.244.0.7:3000
```
El Service tiene **3 endpoints**, uno por pod. En el navegador (http://localhost:3030) se abre el dashboard *Práctica Kubernetes · Deployment y ReplicaSet*. Arriba, **"Atendido por"** muestra el pod que respondió.
📸 `capturas/03-service.png` · 📸 `capturas/03b-grafana-navegador.png`

### 6.4 Autorreparación (ReplicaSet)
Se borra un pod y el ReplicaSet crea otro de inmediato para volver a 3:
```
PS> kubectl -n grafana delete pod grafana-79c668fb8-2txm9
NAME                      READY   STATUS    AGE
grafana-79c668fb8-4pllm   1/1     Running   59s
grafana-79c668fb8-mjv2k   0/1     Running   3s     ← pod nuevo
grafana-79c668fb8-ptdz8   1/1     Running   59s
```
📸 `capturas/04-autorreparacion.png`

### 6.5 Escalado
```
PS> kubectl -n grafana scale deployment grafana --replicas=5
replicaset.apps/grafana-79c668fb8   DESIRED 5   CURRENT 5   READY 5
```
Escalar **no** crea un ReplicaSet nuevo: solo cambia `DESIRED` del existente.
📸 `capturas/05-escalado.png`

### 6.6 Rolling update (nuevo ReplicaSet)
```
PS> kubectl -n grafana set image deployment/grafana grafana=grafana/grafana:11.4.0
NAME                DESIRED   CURRENT   READY   IMAGES
grafana-79c668fb8   0         0         0       grafana/grafana:11.3.0
grafana-f5c54bcd5   5         5         5       grafana/grafana:11.4.0
Versión que responde: Grafana 11.4.0
```
El Deployment creó un **ReplicaSet nuevo** y movió los pods de uno en uno, sin bajar de 5 disponibles. El viejo queda en 0 para poder volver atrás.
📸 `capturas/06-rolling-update.png`

### 6.7 Historial y rollback
```
REVISION  CHANGE-CAUSE
1         Versión inicial: Grafana 11.3.0
2         Actualización a Grafana 11.4.0

PS> kubectl -n grafana rollout undo deployment/grafana
grafana-79c668fb8   5   5   5   grafana/grafana:11.3.0
grafana-f5c54bcd5   0   0   0   grafana/grafana:11.4.0
Versión que responde: Grafana 11.3.0
```
📸 `capturas/07-rollback.png`

### 6.8 Comparación: ReplicaSet sin Deployment
```
PS> kubectl -n grafana set image replicaset/grafana-rs-solo grafana=grafana/grafana:11.4.0
POD                     IMAGEN                   ESTADO
grafana-rs-solo-bqjm8   grafana/grafana:11.3.0   Running
grafana-rs-solo-s6msw   grafana/grafana:11.3.0   Running
```
Los pods **siguen con 11.3.0**: un ReplicaSet solo garantiza la *cantidad* de pods y no actualiza los existentes. Por eso en la práctica siempre se usa un Deployment.
📸 `capturas/08-replicaset-solo.png`

---

## 7. Usos de Deployment y ReplicaSet

| Necesidad | Cómo la resuelve |
|---|---|
| **Alta disponibilidad** | Varias réplicas detrás de un Service: si un pod o un nodo falla, los demás siguen atendiendo |
| **Autorreparación** | El ReplicaSet recrea los pods que mueren; la *livenessProbe* reinicia los que se cuelgan |
| **Escalar según la demanda** | `kubectl scale`, o automático con un *HorizontalPodAutoscaler* que cambia `replicas` según la CPU |
| **Actualizar sin caída** | Rolling update: pods nuevos entran antes de retirar los viejos (`maxUnavailable: 0`) |
| **Volver atrás rápido** | El historial de ReplicaSets permite `rollout undo` sin reconstruir nada |
| **Entrega continua** | Herramientas CI/CD (Jenkins, Spinnaker, Argo CD) solo cambian la imagen del Deployment |

**Cuándo NO usar Deployment:** aplicaciones con estado y almacenamiento propio por réplica (bases de datos, colas). Ahí van **StatefulSet** y volúmenes persistentes. En esta práctica cada réplica de Grafana usa un `emptyDir`; en producción se conectaría a una base de datos externa (PostgreSQL/MySQL) para compartir usuarios y dashboards creados desde la interfaz.

## 8. Conclusiones

- El **Deployment** es el objeto con el que se trabaja; el **ReplicaSet** es su herramienta interna para mantener el número de pods. Cada versión de la plantilla genera un ReplicaSet distinto.
- Kubernetes es **declarativo**: se describe el estado deseado (3 réplicas, imagen 11.3.0) y los controladores lo mantienen aunque se borren pods.
- Gracias al historial de ReplicaSets, actualizar y revertir son operaciones de un solo comando y sin interrupción del servicio.
- Exponer con un **Service** desacopla el acceso de los pods: estos cambian de nombre e IP, pero la dirección de acceso es siempre la misma.
