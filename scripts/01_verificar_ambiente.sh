#!/usr/bin/env bash
# Diagnóstico somente leitura para preparar o experimento.
# Não instala pacotes, não usa sudo e não altera configurações.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTDIR="$ROOT/dados/diagnostico"
mkdir -p "$OUTDIR"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$OUTDIR/diagnostico_${STAMP}.txt"

section() {
  printf '\n\n========== %s ==========\n' "$1" | tee -a "$OUT"
}
run() {
  local label="$1"; shift
  printf '\n--- %s ---\n' "$label" | tee -a "$OUT"
  if command -v "$1" >/dev/null 2>&1; then
    "$@" 2>&1 | tee -a "$OUT" || printf '[aviso: comando retornou código diferente de zero]\n' | tee -a "$OUT"
  else
    printf '[não encontrado: %s]\n' "$1" | tee -a "$OUT"
  fi
}

: > "$OUT"
printf 'Relatório de diagnóstico do ambiente\nData local: %s\nHost: %s\n' "$(date --iso-8601=seconds 2>/dev/null || date)" "$(hostname)" | tee -a "$OUT"
printf 'Este relatório foi gerado em modo somente leitura.\n' | tee -a "$OUT"

section 'Sistema operacional e kernel'
cat /etc/os-release 2>&1 | tee -a "$OUT" || true
run 'Kernel' uname -a
run 'Arquitetura' uname -m
run 'Uptime' uptime

section 'CPU e topologia'
run 'Resumo lscpu' lscpu
run 'Topologia por CPU lógico' lscpu -e=CPU,CORE,SOCKET,NODE,ONLINE
run 'CPUs online' bash -c 'cat /sys/devices/system/cpu/online 2>/dev/null || true'
run 'Sibling CPUs por núcleo (CPU 0 como exemplo)' bash -c 'cat /sys/devices/system/cpu/cpu0/topology/thread_siblings_list 2>/dev/null || true'
run 'Governador de frequência por CPU' bash -c 'for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do [ -r "$f" ] && printf "%s: %s\n" "$f" "$(cat "$f")"; done'
run 'Boost/turbo AMD/Intel quando exposto pelo kernel' bash -c 'for f in /sys/devices/system/cpu/cpufreq/boost /sys/devices/system/cpu/intel_pstate/no_turbo; do [ -r "$f" ] && printf "%s: %s\n" "$f" "$(cat "$f")"; done'

section 'Memória e armazenamento'
run 'Memória e swap' free -h
run 'Espaço em disco' df -h "$ROOT"
run 'Dispositivos de bloco' lsblk -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINT

section 'Docker'
run 'Versão do Docker' docker --version
run 'Versão do Docker Compose' docker compose version
run 'Resumo Docker (sem listar contêineres ou imagens)' docker info --format 'ServerVersion={{.ServerVersion}}\nStorageDriver={{.Driver}}\nCgroupDriver={{.CgroupDriver}}\nCgroupVersion={{.CgroupVersion}}\nOperatingSystem={{.OperatingSystem}}\nArchitecture={{.Architecture}}\nNCPU={{.NCPU}}\nMemTotal={{.MemTotal}}\nDockerRootDir={{.DockerRootDir}}'
run 'Permissão para consultar o Docker' docker ps --format 'table {{.Names}}\t{{.Status}}'

section 'cgroups v2 e PSI'
run 'Tipo de filesystem em /sys/fs/cgroup' stat -fc '%T' /sys/fs/cgroup
run 'Controladores disponíveis' bash -c 'cat /sys/fs/cgroup/cgroup.controllers 2>/dev/null || true'
run 'Controladores habilitados no nível raiz' bash -c 'cat /sys/fs/cgroup/cgroup.subtree_control 2>/dev/null || true'
run 'Pressão de CPU (PSI)' bash -c 'cat /proc/pressure/cpu 2>/dev/null || true'
run 'Pressão de memória (PSI)' bash -c 'cat /proc/pressure/memory 2>/dev/null || true'
run 'Configuração de swap' bash -c 'cat /proc/swaps 2>/dev/null || true'

section 'Ferramentas de desenvolvimento e medição'
run 'Git' git --version
run 'Python' python3 --version
run 'Java' java -version
run 'Maven' mvn -version
run 'stress-ng' stress-ng --version
run 'bpftrace' bpftrace --version
run 'Make' make --version

section 'Temperatura (se sensores já estiverem disponíveis)'
run 'Leitura de sensores' sensors

section 'Fim'
printf 'Relatório salvo em: %s\n' "$OUT" | tee -a "$OUT"
printf '\nDiagnóstico concluído. Nenhuma configuração do sistema foi alterada.\n' | tee -a "$OUT"
