#!/usr/bin/env bash
# =============================================================================
#  PRUEBA DE HUMO del despliegue en Kubernetes
#
#  Comprueba, contra el clúster al que apunta kubectl, que:
#   1. Los Deployments backend y frontend tienen todas sus réplicas listas.
#   2. El backend responde 200 en /api/health con "success": true.
#   3. El frontend responde 200 y entrega el index.html de la SPA.
#   4. El frontend alcanza al backend por DNS interno (backend.smartstock:3001).
#
#  Sale con código 0 si todo pasa y 1 si algo falla (el job de CI queda rojo).
# =============================================================================
set -uo pipefail

NS="${NS:-smartstock}"
fallos=0
pf_pids=()

ok()    { echo "  ✅ $1"; }
falla() { echo "  ❌ $1"; fallos=$((fallos + 1)); }

limpiar() { for p in "${pf_pids[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null; done; }
trap limpiar EXIT

echo "== 1. Réplicas listas =="
for d in backend frontend; do
  deseadas=$(kubectl -n "$NS" get deploy "$d" -o jsonpath='{.spec.replicas}' 2>/dev/null)
  listas=$(kubectl -n "$NS" get deploy "$d" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)
  if [ -n "$deseadas" ] && [ "${listas:-0}" = "$deseadas" ]; then
    ok "$d: ${listas}/${deseadas} réplicas listas"
  else
    falla "$d: ${listas:-0}/${deseadas:-?} réplicas listas"
  fi
done

echo "== 2 y 3. Endpoints HTTP (port-forward) =="
kubectl -n "$NS" port-forward svc/backend 13001:3001 >/dev/null 2>&1 & pf_pids+=($!)
kubectl -n "$NS" port-forward svc/frontend 18080:80 >/dev/null 2>&1 & pf_pids+=($!)

# esperar a que los port-forward acepten conexiones
for _ in $(seq 1 20); do
  curl -s -o /dev/null http://127.0.0.1:13001/api/health && curl -s -o /dev/null http://127.0.0.1:18080/ && break
  sleep 1
done

salud=$(curl -s -w '\n%{http_code}' http://127.0.0.1:13001/api/health)
codigo=$(tail -n1 <<<"$salud"); cuerpo=$(head -n -1 <<<"$salud")
echo "     GET /api/health -> $codigo $cuerpo"
if [ "$codigo" = "200" ] && grep -q '"success":true' <<<"$cuerpo"; then
  ok "backend sano"
else
  falla "backend no responde correctamente"
fi

pagina=$(curl -s -w '\n%{http_code}' http://127.0.0.1:18080/)
codigo=$(tail -n1 <<<"$pagina")
echo "     GET / (frontend) -> $codigo"
if [ "$codigo" = "200" ] && grep -qi '<div id="root"' <<<"$pagina"; then
  ok "frontend entrega la SPA"
else
  falla "frontend no entrega index.html"
fi

echo "== 4. Comunicación interna frontend -> backend =="
pod=$(kubectl -n "$NS" get pod -l app=smartstock-frontend -o jsonpath='{.items[0].metadata.name}')
if kubectl -n "$NS" exec "$pod" -- wget -qO- "http://backend.${NS}.svc.cluster.local:3001/api/health" | grep -q '"success":true'; then
  ok "el pod $pod llega al backend por DNS del clúster"
else
  falla "el frontend no alcanza al backend dentro del clúster"
fi

echo
if [ "$fallos" -eq 0 ]; then
  echo "PRUEBA DE HUMO: OK ✅"
  exit 0
else
  echo "PRUEBA DE HUMO: ${fallos} fallo(s) ❌"
  exit 1
fi
