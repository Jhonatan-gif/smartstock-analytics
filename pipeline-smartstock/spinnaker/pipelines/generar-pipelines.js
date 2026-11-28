// Genera los pipelines de Spinnaker (JSON) para SmartStock.
// Uso: node pipeline-smartstock/spinnaker/pipelines/generar-pipelines.js
// Después: powershell -File pipeline-smartstock/spinnaker/cargar-pipelines.ps1
const fs = require("fs");
const path = require("path");
const OUT = process.argv[2] || __dirname;

const ACCOUNT = "k8s-local";
const REG = "localhost:5001";

function app(ns, nodePort, entorno) {
  const labels = (name) => ({ app: name, entorno });
  return [
    { apiVersion: "v1", kind: "Namespace", metadata: { name: ns } },
    {
      apiVersion: "apps/v1", kind: "Deployment",
      metadata: { name: "backend", namespace: ns, labels: labels("smartstock-backend") },
      spec: {
        replicas: 2,
        selector: { matchLabels: { app: "smartstock-backend" } },
        strategy: { type: "RollingUpdate", rollingUpdate: { maxUnavailable: 0, maxSurge: 1 } },
        template: {
          metadata: { labels: labels("smartstock-backend") },
          spec: {
            containers: [{
              name: "backend",
              image: `${REG}/smartstock-backend:\${BACKEND_TAG}`,
              imagePullPolicy: "Always",
              ports: [{ containerPort: 3001 }],
              env: [
                { name: "NODE_ENV", value: "production" },
                { name: "PORT", value: "3001" },
                { name: "ENTORNO", value: entorno },
              ],
              readinessProbe: { httpGet: { path: "/api/health", port: 3001 }, initialDelaySeconds: 3, periodSeconds: 5 },
              livenessProbe: { httpGet: { path: "/api/health", port: 3001 }, initialDelaySeconds: 10, periodSeconds: 10 },
              resources: { requests: { cpu: "50m", memory: "64Mi" }, limits: { cpu: "250m", memory: "256Mi" } },
            }],
          },
        },
      },
    },
    {
      apiVersion: "v1", kind: "Service",
      metadata: { name: "backend", namespace: ns },
      spec: { selector: { app: "smartstock-backend" }, ports: [{ port: 3001, targetPort: 3001 }] },
    },
    {
      apiVersion: "apps/v1", kind: "Deployment",
      metadata: { name: "frontend", namespace: ns, labels: labels("smartstock-frontend") },
      spec: {
        replicas: 2,
        selector: { matchLabels: { app: "smartstock-frontend" } },
        strategy: { type: "RollingUpdate", rollingUpdate: { maxUnavailable: 0, maxSurge: 1 } },
        template: {
          metadata: { labels: labels("smartstock-frontend") },
          spec: {
            containers: [{
              name: "frontend",
              image: `${REG}/smartstock-frontend:\${FRONTEND_TAG}`,
              imagePullPolicy: "Always",
              ports: [{ containerPort: 80 }],
              readinessProbe: { httpGet: { path: "/", port: 80 }, initialDelaySeconds: 2, periodSeconds: 5 },
              livenessProbe: { httpGet: { path: "/", port: 80 }, initialDelaySeconds: 10, periodSeconds: 10 },
              resources: { requests: { cpu: "25m", memory: "32Mi" }, limits: { cpu: "200m", memory: "128Mi" } },
            }],
          },
        },
      },
    },
    {
      apiVersion: "v1", kind: "Service",
      metadata: { name: "frontend", namespace: ns },
      spec: { type: "NodePort", selector: { app: "smartstock-frontend" }, ports: [{ port: 80, targetPort: 80, nodePort }] },
    },
  ];
}

// Prueba de humo: un Job de Kubernetes que consulta los servicios desde dentro del clúster
function smoke(ns) {
  const script = [
    "set -e",
    `echo "== Prueba de humo en ${ns} =="`,
    "i=0; until curl -fs http://backend:3001/api/health >/dev/null; do i=$((i+1)); [ $i -ge 30 ] && exit 1; sleep 2; done",
    "salud=$(curl -fs http://backend:3001/api/health); echo \"GET /api/health -> $salud\"",
    "echo \"$salud\" | grep -q '\"success\":true' && echo 'OK backend sano'",
    "curl -fs http://frontend/ | grep -q 'id=\"root\"' && echo 'OK frontend entrega la SPA'",
    "echo 'PRUEBA DE HUMO: OK'",
  ].join("\n");
  return {
    apiVersion: "batch/v1", kind: "Job",
    metadata: { name: "prueba-humo", namespace: ns },
    spec: {
      backoffLimit: 0,
      ttlSecondsAfterFinished: 900,
      template: {
        spec: {
          restartPolicy: "Never",
          containers: [{ name: "curl", image: "curlimages/curl:8.10.1", command: ["sh", "-c", script] }],
        },
      },
    },
  };
}

const deploy = (refId, requires, name, ns, nodePort, entorno) => ({
  refId, requisiteStageRefIds: requires, type: "deployManifest", name,
  account: ACCOUNT, cloudProvider: "kubernetes", source: "text",
  manifests: app(ns, nodePort, entorno),
  moniker: { app: "smartstock" },
  skipExpressionEvaluation: false,
  trafficManagement: { enabled: false, options: { enableTraffic: false, services: [] } },
});

const runJob = (refId, requires, name, ns) => ({
  refId, requisiteStageRefIds: requires, type: "runJobManifest", name,
  account: ACCOUNT, credentials: ACCOUNT, cloudProvider: "kubernetes", application: "smartstock",
  source: "text", manifest: smoke(ns), consumeArtifactSource: "none", alias: "runJob",
});

// Etiqueta a desplegar: la que publicó Jenkins (spinnaker.properties) o el parámetro manual
const tag = (k) =>
  `\${trigger.type == 'jenkins' && trigger.properties != null && trigger.properties['${k}'] != null ? trigger.properties['${k}'] : parameters['${k}']}`;

const entrega = {
  id: "smartstock-entrega-continua",
  application: "smartstock",
  name: "Entrega continua",
  description: "Jenkins publica la imagen → staging → prueba de humo → aprobación → producción → prueba de humo",
  keepWaitingPipelines: false,
  limitConcurrent: true,
  parameterConfig: [
    { name: "BACKEND_TAG", label: "Versión backend", default: "latest", description: "Etiqueta de localhost:5001/smartstock-backend (solo en ejecución manual)", required: true, hasOptions: false, options: [] },
    { name: "FRONTEND_TAG", label: "Versión frontend", default: "latest", description: "Etiqueta de localhost:5001/smartstock-frontend (solo en ejecución manual)", required: true, hasOptions: false, options: [] },
  ],
  triggers: [
    { type: "jenkins", enabled: true, master: "jenkins-local", job: "smartstock-analytics/job/develop", propertyFile: "spinnaker.properties" },
  ],
  stages: [
    {
      refId: "1", requisiteStageRefIds: [], type: "evaluateVariables", name: "Versión a desplegar",
      variables: [
        { key: "BACKEND_TAG", value: tag("BACKEND_TAG") },
        { key: "FRONTEND_TAG", value: tag("FRONTEND_TAG") },
      ],
    },
    deploy("2", ["1"], "Deploy a staging", "smartstock-staging", 30091, "staging"),
    runJob("3", ["2"], "Prueba de humo · staging", "smartstock-staging"),
    {
      refId: "4", requisiteStageRefIds: ["3"], type: "manualJudgment", name: "¿Promover a producción?",
      instructions: "Revisa staging en http://localhost:8091 y el resultado de la prueba de humo. 'Continue' despliega en producción; 'Stop' cancela.",
      judgmentInputs: [],
      failPipeline: true, notifications: [], stageTimeoutMs: 3600000,
    },
    deploy("5", ["4"], "Deploy a producción", "smartstock-prod", 30092, "produccion"),
    runJob("6", ["5"], "Prueba de humo · producción", "smartstock-prod"),
  ],
};

const undo = (refId, kindName) => ({
  refId, requisiteStageRefIds: [], type: "undoRolloutManifest", name: `Rollback ${kindName.split(" ")[1]}`,
  account: ACCOUNT, cloudProvider: "kubernetes", location: "smartstock-prod",
  manifestName: kindName, mode: "static", numRevisionsBack: 1,
});

const rollback = {
  id: "smartstock-rollback-produccion",
  application: "smartstock",
  name: "Rollback producción",
  description: "Vuelve backend y frontend de producción a la versión anterior",
  keepWaitingPipelines: false,
  limitConcurrent: true,
  triggers: [],
  stages: [undo("1", "deployment backend"), undo("2", "deployment frontend")],
};

const aplicacion = {
  job: [{
    type: "createApplication",
    application: { name: "smartstock", email: "equipo@smartstock.local", cloudProviders: "kubernetes", description: "SmartStock Analytics — entrega continua con Spinnaker" },
  }],
  application: "smartstock",
  description: "Crear aplicación smartstock",
};

fs.writeFileSync(path.join(OUT, "entrega-continua.json"), JSON.stringify(entrega, null, 2) + "\n");
fs.writeFileSync(path.join(OUT, "rollback-produccion.json"), JSON.stringify(rollback, null, 2) + "\n");
fs.writeFileSync(path.join(OUT, "aplicacion.json"), JSON.stringify(aplicacion, null, 2) + "\n");
console.log("ok");
