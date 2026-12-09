#!/usr/bin/env bash
set -Eeuo pipefail

# Experimento noisy-neighbor: seis condições.
# Uso:
#   ./scripts/coleta/executar_experimento.sh --pilot
#   ./scripts/coleta/executar_experimento.sh --full

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

LOCK_FILE="/tmp/so-noisy-neighbor-experiment.lock"

# O processo flock mantém o bloqueio durante toda a execução.
# -o impede que o descritor do lock seja herdado pelo script e seus filhos.
if [[ "${SO_NOISY_NEIGHBOR_LOCKED:-0}" != "1" ]]; then
  set +e
  flock -n -E 200 -o "$LOCK_FILE" \
    env SO_NOISY_NEIGHBOR_LOCKED=1 bash "$0" "$@"
  rc=$?
  set -e

  if [[ "$rc" -eq 200 ]]; then
    echo "ERRO: já existe outra execução do experimento ativa." >&2
  fi
  exit "$rc"
fi

COMPOSE_FILE="ambiente/paper/compose.yaml"
MINECRAFT="so-noisy-neighbor-minecraft"
STRESS="so-noisy-neighbor-stress"
COLLECTOR="scripts/coleta/coletor_sistema.py"

# Estado inicial congelado do mundo experimental. Ajuste apenas se os caminhos
# reais do projeto forem diferentes. A origem nunca é modificada pelo script.
WORLD_NAME="world-farmworld-teste"
WORLD_DIR="ambiente/paper/data/${WORLD_NAME}"
WORLD_BASELINE="recursos/meterstick/FarmWorld-experimental-baseline"

MODE="${1:---pilot}"

case "$MODE" in
  --pilot)
    # Piloto operacional curto: valida coleta, carga, quotas e limpeza.
    # Não usar estes dados como amostra da campanha experimental.
    REPETITIONS=1
    WARMUP=15
    MEASURE=30
    COOLDOWN=5
    ;;
  --full)
    REPETITIONS=10
    WARMUP=120
    MEASURE=420
    COOLDOWN=10
    ;;
  *)
    echo "Uso: $0 [--pilot|--full]" >&2
    exit 2
    ;;
esac

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT="resultados/automacao/${MODE#--}_${STAMP}"
mkdir -p resultados/automacao
if ! mkdir "$OUT"; then
  echo "ERRO: a pasta de resultados já existe: $OUT" >&2
  exit 1
fi

mkdir -p "$OUT"/{sistema,stress,coletores,config}
MANIFEST="$OUT/manifest.csv"

printf '%s\n' \
  'run_id,repetition,condition,target_cpu,quota_cpu,warmup_s,measurement_s,start_utc,end_utc,system_csv,stress_log,cpu_max' \
  > "$MANIFEST"


COLLECTOR_PID=""
CAMPAIGN_COMPLETED=0

progress_render() {
  local label="$1" elapsed="$2" total="$3"
  local width=24 filled empty pct remaining bar

  (( total > 0 )) || total=1
  (( elapsed > total )) && elapsed="$total"

  filled=$((elapsed * width / total))
  empty=$((width - filled))
  pct=$((elapsed * 100 / total))
  remaining=$((total - elapsed))

  printf -v bar '%*s' "$filled" ''
  bar="${bar// /#}"
  printf -v empty '%*s' "$empty" ''

  printf '\r%-14s [%s%s] %3d%% | decorrido %3ds | restante %3ds' \
    "$label" "$bar" "$empty" "$pct" "$elapsed" "$remaining"
}

progress_wait() {
  local label="$1" total="$2" elapsed=0

  while (( elapsed < total )); do
    progress_render "$label" "$elapsed" "$total"
    sleep 1
    ((elapsed+=1))
  done

  progress_render "$label" "$total" "$total"
  printf '\n'
}

stop_collector() {
  local pid="${COLLECTOR_PID:-}"
  local state=""

  [[ -n "$pid" ]] || return 0

  # Primeiro tenta o encerramento normal para que o CSV seja fechado.
  kill -INT "$pid" 2>/dev/null || true

  for _ in $(seq 1 5); do
    state="$(ps -o stat= -p "$pid" 2>/dev/null || true)"
    if [[ -z "$state" || "$state" == Z* ]]; then
      break
    fi
    sleep 1
  done

  state="$(ps -o stat= -p "$pid" 2>/dev/null || true)"
  if [[ -n "$state" && "$state" != Z* ]]; then
    kill -TERM "$pid" 2>/dev/null || true
    sleep 1
  fi

  state="$(ps -o stat= -p "$pid" 2>/dev/null || true)"
  if [[ -n "$state" && "$state" != Z* ]]; then
    kill -KILL "$pid" 2>/dev/null || true
  fi

  wait "$pid" 2>/dev/null || true
  COLLECTOR_PID=""
}

cleanup() {
  trap - EXIT INT TERM
  echo
  echo "Encerrando coletores e restaurando os contêineres..."

  stop_collector

  # Em caso de falha/interrupção, tenta deixar o servidor disponível.
  # Em caso de sucesso, ele permanece parado para não continuar acumulando
  # heap depois que os dados já foram coletados.
  if [[ "$CAMPAIGN_COMPLETED" -ne 1 && "$(docker inspect -f '{{.State.Running}}' "$MINECRAFT" 2>/dev/null || true)" != "true" ]]; then
    docker start "$MINECRAFT" >/dev/null 2>&1 || \
      echo "AVISO: não consegui iniciar o contêiner Minecraft no cleanup." >&2
  fi

  # Recriar o serviço remove qualquer quota residual de NanoCPUs.
  if ! docker compose -f "$COMPOSE_FILE" \
      up -d --no-deps --force-recreate noisy-neighbor; then
    echo "AVISO: não consegui restaurar automaticamente o contêiner." >&2
    echo "Confira manualmente: docker exec $STRESS cat /sys/fs/cgroup/cpu.max" >&2
  fi

  echo "Saída desta execução: $OUT"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Verificações iniciais: falhar cedo é melhor que produzir dados inúteis.
for f in "$COMPOSE_FILE" "$COLLECTOR" \
         "ambiente/paper/data/plugins/tick-metrics.jar"; do
  if [[ ! -f "$f" ]]; then
    echo "ERRO: arquivo necessário não encontrado: $f" >&2
    exit 1
  fi
done

if [[ ! -d "$WORLD_BASELINE" || ! -f "$WORLD_BASELINE/level.dat" ]]; then
  echo "ERRO: baseline do mundo ausente ou inválida: $WORLD_BASELINE" >&2
  exit 1
fi
if [[ "$WORLD_DIR" == "" || "$WORLD_DIR" == "/" || ! -d "$(dirname "$WORLD_DIR")" ]]; then
  echo "ERRO: caminho de destino do mundo inseguro/inválido: $WORLD_DIR" >&2
  exit 1
fi

# Os contêineres podem estar parados desde a última coleta diagnóstica.
# Sobe os dois serviços sem forçar recriação do Minecraft.
echo "Preparando os contêineres Minecraft e stress..."
docker compose -f "$COMPOSE_FILE" up -d minecraft noisy-neighbor

docker inspect "$MINECRAFT" >/dev/null
docker inspect "$STRESS" >/dev/null

if [[ "$(docker inspect -f '{{.State.Running}}' "$MINECRAFT")" != "true" ]]; then
  echo "ERRO: o contêiner Minecraft não está em execução." >&2
  exit 1
fi

if ! docker exec "$STRESS" stress-ng --version >/dev/null 2>&1; then
  echo "ERRO: stress-ng não está disponível no contêiner." >&2
  exit 1
fi

python3 -m py_compile "$COLLECTOR"

echo "Modo: $MODE"
echo "Repetições por condição: $REPETITIONS"
echo "Aquecimento: ${WARMUP}s | Medição: ${MEASURE}s | Intervalo: ${COOLDOWN}s"
if [[ "$MODE" == "--pilot" ]]; then
  echo "Piloto curto: duração nominal aproximada de 5 minutos (6 condições)."
  echo "Use-o para validar a automação, não como resultado experimental final."
fi
echo "Resultados: $OUT"
echo
echo "Antes de CADA execução: o script parará o Minecraft, restaurará"
echo "o mundo de referência e iniciará novamente o servidor e o stress container."
echo "Não inicie outra carga concorrente durante a campanha."
echo

for ((rep=1; rep<=REPETITIONS; rep++)); do
  # Randomiza a ordem das seis condições em cada repetição.
  mapfile -t CONDITIONS < <(
    printf '%s\n' B P50 P75 P100 M50 M75 | shuf
  )

  echo "========== REPETIÇÃO $rep/$REPETITIONS =========="

  for cond in "${CONDITIONS[@]}"; do
    case "$cond" in
      B)
        target="0"
        quota="none"
        load="0"
        expected_cpu_max="max 100000"
        ;;
      P50)
        target="0.5"
        quota="none"
        load="50"
        expected_cpu_max="max 100000"
        ;;
      P75)
        target="0.75"
        quota="none"
        load="75"
        expected_cpu_max="max 100000"
        ;;
      P100)
        target="1.0"
        quota="none"
        load="100"
        expected_cpu_max="max 100000"
        ;;
      M50)
        target="0.5"
        quota="0.5"
        load="100"
        expected_cpu_max="50000 100000"
        ;;
      M75)
        target="0.75"
        quota="0.75"
        load="100"
        expected_cpu_max="75000 100000"
        ;;
    esac

    run_stamp="$(date -u +%Y%m%dT%H%M%SZ)"
    run_id="${run_stamp}_r${rep}_${cond}"
    system_csv="$OUT/sistema/${run_id}.csv"
    collector_log="$OUT/coletores/${run_id}.log"
    stress_log="$OUT/stress/${run_id}.log"
    config_file="$OUT/config/${run_id}.txt"

    echo
    echo "---- $run_id ----"
    echo "Condição=$cond | alvo=$target CPU | quota=$quota | carga=$load%"

    # Cada execução é uma unidade experimental independente:
    # 1) parar Minecraft para garantir que todos os arquivos foram fechados;
    # 2) restaurar o mundo congelado;
    # 3) reiniciar Minecraft e esperar o servidor ficar pronto;
    # 4) recriar o container de estresse para remover quotas residuais.
    echo "Parando Minecraft para restaurar o estado inicial..."
    docker stop --time 60 "$MINECRAFT" >/dev/null

    restore_tmp="${WORLD_DIR}.restore-tmp-$$"
    if [[ -e "$restore_tmp" ]]; then
      rm -rf -- "$restore_tmp"
    fi
    cp -a -- "$WORLD_BASELINE" "$restore_tmp"
    rm -rf -- "$WORLD_DIR"
    mv -- "$restore_tmp" "$WORLD_DIR"
    echo "Mundo restaurado de $WORLD_BASELINE"

    # Recriar o container de carga remove qualquer quota residual.
    docker compose -f "$COMPOSE_FILE" \
      up -d --no-deps --force-recreate noisy-neighbor

    echo "Iniciando Minecraft com o mundo restaurado..."
    minecraft_start_epoch="$(date +%s)"
    docker start "$MINECRAFT" >/dev/null
    server_ready=0
    ready_deadline=$((SECONDS + 180))
    while (( SECONDS < ready_deadline )); do
      if [[ "$(docker inspect -f '{{.State.Running}}' "$MINECRAFT" 2>/dev/null || true)" != "true" ]]; then
        echo "ERRO: Minecraft parou durante a inicialização." >&2
        docker logs --since "$minecraft_start_epoch" "$MINECRAFT" 2>&1 | tail -n 80 >&2 || true
        exit 1
      fi
      if docker logs --since "$minecraft_start_epoch" "$MINECRAFT" 2>&1 | grep -qE 'Done \([0-9.]+s\)!'; then
        server_ready=1
        break
      fi
      sleep 2
    done
    if [[ "$server_ready" -ne 1 ]]; then
      echo "ERRO: Minecraft não ficou pronto em até 180 segundos." >&2
      docker logs --since "$minecraft_start_epoch" "$MINECRAFT" 2>&1 | tail -n 80 >&2 || true
      exit 1
    fi
    echo "Minecraft pronto; o aquecimento começará antes da medição."

    if [[ "$quota" != "none" ]]; then
      docker update --cpus "$quota" "$STRESS"
    fi

    actual_cpu_max="$(
      docker exec "$STRESS" cat /sys/fs/cgroup/cpu.max |
        tr -s ' ' | sed 's/^ //;s/ $//'
    )"

    {
      echo "run_id=$run_id"
      echo "condition=$cond"
      echo "repetition=$rep"
      echo "target_cpu_equivalent=$target"
      echo "quota_cpu=$quota"
      echo "cpu_max=$actual_cpu_max"
      echo "cpuset=$(docker inspect -f '{{.HostConfig.CpusetCpus}}' "$STRESS")"
      echo "minecraft_container=$MINECRAFT"
      echo "stress_container=$STRESS"
      echo "world_name=$WORLD_NAME"
      echo "world_baseline=$WORLD_BASELINE"
      echo "world_restored_before_run=true"
      echo "minecraft_restarted_before_run=true"
      echo "stress_container_recreated_before_run=true"
      echo "warmup_seconds=$WARMUP"
      echo "measurement_seconds=$MEASURE"
      echo "recorded_utc=$(date -u +%FT%TZ)"
      docker inspect "$STRESS" \
        --format 'NanoCpus={{.HostConfig.NanoCpus}} CPUQuota={{.HostConfig.CpuQuota}} CPUPeriod={{.HostConfig.CpuPeriod}}'
    } > "$config_file"

    if [[ "$actual_cpu_max" != "$expected_cpu_max" ]]; then
      echo "ERRO: cpu.max inesperado: '$actual_cpu_max'." >&2
      echo "Esperado: '$expected_cpu_max'. Nenhuma medição será iniciada." >&2
      exit 1
    fi

    # O coletor registra também o período de aquecimento.
    python3 "$COLLECTOR" "$system_csv" \
      > "$collector_log" 2>&1 &
    COLLECTOR_PID=$!

    progress_wait "Aquecimento" "$WARMUP"
    start_utc="$(date -u +%FT%TZ)"

    if [[ "$cond" == "B" ]]; then
      echo "Baseline: sem stress-ng durante ${MEASURE}s."
      progress_wait "Medição B" "$MEASURE"
      : > "$stress_log"
    else
      echo "Iniciando stress-ng: carga=$load%, método=int64."

      container_log="/tmp/${run_id}.stress.log"
      container_status="/tmp/${run_id}.stress.exit"

      # Inicia a carga no contêiner e redireciona todos os descritores
      # para que o cliente docker exec não fique preso ao processo filho.
      remote_cmd="rm -f '$container_log' '$container_status'; ( stress-ng --cpu 1 --cpu-method int64 --cpu-load '$load' --timeout '${MEASURE}s' --metrics-brief > '$container_log' 2>&1; rc=\$?; printf '%s\n' \"\$rc\" > '$container_status' ) </dev/null >/dev/null 2>&1 &"

      if ! timeout 8s docker exec "$STRESS" sh -c "$remote_cmd"; then
        echo "ERRO: não consegui iniciar stress-ng no contêiner." >&2
        exit 1
      fi

      # Limite global de espera; cada consulta ao Docker também tem timeout.
      stress_done=0
      wait_start=$SECONDS
      deadline=$((SECONDS + MEASURE + 30))

      while (( SECONDS < deadline )); do
        elapsed=$((SECONDS - wait_start))
        progress_render "Medição $cond" "$elapsed" "$MEASURE"

        if timeout 3s docker exec "$STRESS" \
          test -f "$container_status" >/dev/null 2>&1; then
          stress_done=1
          break
        fi
        sleep 1
      done

      elapsed=$((SECONDS - wait_start))
      progress_render "Medição $cond" "$MEASURE" "$MEASURE"
      printf '\n'

      if [[ "$stress_done" -ne 1 ]]; then
        echo "ERRO: stress-ng não terminou dentro do prazo." >&2
        timeout 5s docker exec "$STRESS" \
          sh -c 'pkill -x stress-ng 2>/dev/null || true' || true
        exit 1
      fi

      if ! timeout 5s docker exec "$STRESS" \
          cat "$container_log" > "$stress_log"; then
        echo "ERRO: não consegui copiar o log de stress-ng." >&2
        exit 1
      fi

      if ! stress_exit="$(timeout 5s docker exec "$STRESS" \
          cat "$container_status")"; then
        echo "ERRO: não consegui ler o estado de stress-ng." >&2
        exit 1
      fi

      if [[ "$stress_exit" != "0" ]]; then
        echo "ERRO: stress-ng terminou com código $stress_exit." >&2
        exit 1
      fi
    fi

    end_utc="$(date -u +%FT%TZ)"
    progress_wait "Intervalo" "$COOLDOWN"

    # O encerramento do coletor tem prazo e fecha o CSV antes do manifesto.
    stop_collector

    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,"%s"\n' \
      "$run_id" "$rep" "$cond" "$target" "$quota" \
      "$WARMUP" "$MEASURE" "$start_utc" "$end_utc" \
      "$system_csv" "$stress_log" "$actual_cpu_max" \
      >> "$MANIFEST"

    echo "Fim: $end_utc"
    echo "Sistema: $system_csv"
    echo "Carga: $stress_log"
  done
done

echo
echo "Todas as condições terminaram."
echo "Manifesto: $MANIFEST"
echo "Resultados: $OUT"
echo
echo "Parando Minecraft após a coleta para evitar crescimento de heap em idle..."
if docker stop --time 120 "$MINECRAFT" >/dev/null; then
  CAMPAIGN_COMPLETED=1
  echo "Minecraft parado. Os arquivos de resultados foram preservados."
else
  echo "ERRO: não consegui encerrar o Minecraft normalmente." >&2
  exit 1
fi
