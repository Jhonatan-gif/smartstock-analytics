#!/usr/bin/env bash
# =============================================================================
#  EJECUCIÓN SELECTIVA (equivalente a detectChanges.groovy de Jenkins)
#
#  - Ramas protegidas (main, develop, release/*, hotfix/*) -> todo.
#  - Otras ramas (feature/*, PRs) -> diff contra develop (GitFlow).
#  - Si cambian archivos globales (.circleci/, sonar-project.properties,
#    docker-compose) -> todo.
#
#  Salida (stdout): JSON con los parámetros del pipeline, por ejemplo
#    {"run-backend": true, "run-frontend": false}
#  Los mensajes informativos van a stderr.
# =============================================================================
set -euo pipefail

BRANCH="${CIRCLE_BRANCH:-}"
BASE_BRANCH="${BASE_BRANCH:-develop}"
MODULES=(backend frontend)
GLOBAL_REGEX='^(\.circleci/|k8s/|sonar-project\.properties|docker-compose)'

full=false
base="-"
changed=""

if [[ "$BRANCH" =~ ^(main|develop|release/.+|hotfix/.+)$ ]]; then
  full=true
elif git fetch --no-tags -q origin "+refs/heads/${BASE_BRANCH}:refs/remotes/origin/${BASE_BRANCH}" 2>/dev/null \
     && changed=$(git diff --name-only "origin/${BASE_BRANCH}...HEAD" 2>/dev/null); then
  base="origin/${BASE_BRANCH}"
  if grep -qE "$GLOBAL_REGEX" <<<"$changed"; then
    full=true
  fi
else
  full=true # no se pudo comparar: se ejecuta todo
fi

modo=$([ "$full" = true ] && echo COMPLETO || echo SELECTIVO)
echo "Detección de cambios (modo ${modo}; rama=${BRANCH}; base=${base})" >&2

json="{"
sep=""
for m in "${MODULES[@]}"; do
  hit=false
  if [ "$full" = true ] || grep -q "^${m}/" <<<"$changed"; then
    hit=true
  fi
  echo "  - ${m}: $([ "$hit" = true ] && echo 'se ejecuta' || echo 'sin cambios, se omite')" >&2
  json+="${sep}\"run-${m}\": ${hit}"
  sep=", "
done
json+="}"

echo "$json"
