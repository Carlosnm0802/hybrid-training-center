#!/usr/bin/env bash
# SEC-19: corre todas las pruebas SQL contra la BD LOCAL.
#   1) npx supabase@3.7.0 db reset   (BD local desde las migraciones)
#   2) cada supabase/tests/*.sql en orden, con psql -v ON_ERROR_STOP=1
#   3) se detiene en la primera que falle e imprime cuántas pasaron
#
# Solo local: no recibe argumentos y se niega a correr con --remote o una URL.
# Uso: supabase/tests/run_all.sh
set -euo pipefail

CONTENEDOR=supabase_db_hybrid-training-center
SUPABASE="npx --yes supabase@3.7.0"

# ------------------------------------------
# Candado: nunca contra el proyecto real
# ------------------------------------------
if [ "$#" -gt 0 ]; then
  for arg in "$@"; do
    case "$arg" in
      --remote*|--linked*|--db-url*|*://*|*postgres*|*supabase.co*)
        echo "run_all.sh solo corre en local; no acepta --remote ni URLs (recibió: $arg)" >&2
        exit 2 ;;
    esac
  done
  echo "run_all.sh no recibe argumentos (recibió: $*)" >&2
  exit 2
fi

cd "$(dirname "$0")/../.."

if [ "$(docker inspect -f '{{.State.Running}}' "$CONTENEDOR" 2>/dev/null)" != "true" ]; then
  echo "La BD local no está corriendo. Levántala con: $SUPABASE start" >&2
  exit 1
fi

# ------------------------------------------
# 1) Reset local
# ------------------------------------------
# Sin variables que puedan dirigir el CLI a otra base de datos.
echo "Reset de la BD local…"
salida_reset=$(env -u SUPABASE_DB_URL -u DATABASE_URL -u PGHOST -u PGPORT -u PGUSER \
  -u PGPASSWORD -u PGDATABASE -u PGSERVICE $SUPABASE db reset 2>&1) || {
  echo "$salida_reset" >&2
  echo "FALLÓ el db reset" >&2
  exit 1
}
if ! grep -q "local stack" <<<"$salida_reset"; then
  echo "$salida_reset" >&2
  echo "El reset no confirmó la BD local («local stack»); no se corren las pruebas." >&2
  exit 1
fi
echo "OK db reset (local)"

# ------------------------------------------
# 2) Pruebas en orden
# ------------------------------------------
archivos=(supabase/tests/*.sql)
total=${#archivos[@]}
pasaron=0

for archivo in "${archivos[@]}"; do
  if salida=$(docker exec -i "$CONTENEDOR" psql -U postgres -q -v ON_ERROR_STOP=1 < "$archivo" 2>&1); then
    pasaron=$((pasaron + 1))
    echo "OK     $archivo"
  else
    echo "$salida" | tail -n 15
    echo "FALLÓ  $archivo"
    echo "Pasaron $pasaron de $total pruebas"
    exit 1
  fi
done

echo "Pasaron $pasaron de $total pruebas"
