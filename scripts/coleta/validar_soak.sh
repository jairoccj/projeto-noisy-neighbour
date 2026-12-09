#!/usr/bin/env bash
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
RUN_DIR="${1:-resultados/automacao/soak_20261102T113342Z}"
REPORT_DIR="$RUN_DIR/validacao"
mkdir -p "$REPORT_DIR"
REPORT="$REPORT_DIR/relatorio.txt"

{
  echo "VALIDAÇÃO DO EXPERIMENTO SO-NOISY-NEIGHBOR"
  echo "Data UTC: $(date -u +%FT%TZ)"
  echo "Projeto: $ROOT"
  echo "Execução: $RUN_DIR"
  echo
  if [[ ! -d "$RUN_DIR" ]]; then
    echo "FALHA: pasta da execução não encontrada."
    exit 2
  fi

  echo "========== 1. SINTAXE E MANIFESTO =========="
  bash -n scripts/coleta/executar_experimento.sh && echo "OK: sintaxe Bash" || echo "FALHA: sintaxe Bash"
  [[ -s "$RUN_DIR/manifest.csv" ]] && echo "OK: manifesto presente" || echo "FALHA: manifesto ausente/vazio"

  echo
  echo "========== 2. CSVs, JANELAS, STRESS E TICKS =========="
  python3 - "$RUN_DIR" <<'PY'
import csv, sys, os, glob, math, statistics
root=sys.argv[1]
manifest=os.path.join(root,"manifest.csv")
expected={"B","P50","P75","P100","M50","M75"}
errors=[]; warnings=[]
def say(x): print(x)
def dt(s):
    from datetime import datetime
    try: return datetime.fromisoformat(s.replace("Z","+00:00")).timestamp()
    except Exception: return None
if not os.path.isfile(manifest):
    print("FALHA: manifesto não encontrado"); sys.exit(2)
with open(manifest,newline="",encoding="utf-8-sig") as f:
    rd=csv.DictReader(f); rows=list(rd); headers=rd.fieldnames or []
say(f"Manifesto: {len(rows)} execuções; colunas={headers}")
required={"run_id","repetition","condition","warmup_s","measurement_s","start_utc","end_utc","system_csv","stress_log","cpu_max"}
if required-set(headers): errors.append("Colunas ausentes no manifesto: "+", ".join(sorted(required-set(headers))))
conds=[r.get("condition","") for r in rows]
counts={c:conds.count(c) for c in sorted(expected)}
say("Condições: "+", ".join(f"{k}={v}" for k,v in counts.items()))
if len(rows)!=6: errors.append(f"Esperadas 6 execuções; encontradas {len(rows)}.")
if set(conds)!=expected: errors.append(f"Condições incorretas: {sorted(set(conds))}")
if any(counts[c]!=1 for c in expected): errors.append("Cada condição deve aparecer uma vez.")
total_sys=0
for r in rows:
    rid=r.get("run_id","?"); c=r.get("condition","?")
    a,b=dt(r.get("start_utc","")),dt(r.get("end_utc",""))
    if a is None or b is None: errors.append(f"{rid}: timestamps de início/fim inválidos.")
    else:
        dur=b-a; say(f"  {c}: janela medida {dur:.1f}s")
        if not 410<=dur<=435: warnings.append(f"{rid}: duração da janela {dur:.1f}s, esperado ~420s.")
    if r.get("warmup_s")!="120" or r.get("measurement_s")!="420":
        warnings.append(f"{rid}: warmup/measurement não são 120/420s.")
    sf=r.get("system_csv","")
    if not os.path.isabs(sf): sf=os.path.join(os.getcwd(),sf)
    if not os.path.isfile(sf): errors.append(f"{rid}: CSV de sistema ausente: {sf}")
    else:
        try:
            with open(sf,newline="",encoding="utf-8-sig") as f:
                rd=csv.DictReader(f); sh=rd.fieldnames or []; data=list(rd)
            n=len(data); total_sys+=n
            if n<700: warnings.append(f"{rid}: apenas {n} amostras de sistema.")
            tcol=next((x for x in ("timestamp_utc","timestamp","time_utc","datetime") if x in sh),None)
            if tcol:
                ts=[dt(x.get(tcol,"")) for x in data]; ts=[x for x in ts if x is not None]
                gaps=[y-x for x,y in zip(ts,ts[1:])]
                if gaps and max(gaps)>1.5: warnings.append(f"{rid}: gap de amostragem máximo {max(gaps):.2f}s.")
                if gaps and min(gaps)<0: errors.append(f"{rid}: timestamps do sistema fora de ordem.")
            say(f"  CSV sistema {c}: {n} linhas; colunas={sh}")
        except Exception as e: errors.append(f"{rid}: erro lendo CSV de sistema: {e}")
    lf=r.get("stress_log","")
    if not os.path.isabs(lf): lf=os.path.join(os.getcwd(),lf)
    if not os.path.isfile(lf): errors.append(f"{rid}: log de stress ausente: {lf}")
    elif c!="B":
        txt=open(lf,encoding="utf-8",errors="replace").read().lower()
        if "successful run completed" not in txt: warnings.append(f"{rid}: log stress-ng sem mensagem de conclusão bem-sucedida.")
        say(f"  stress {c}: log presente")
    cm=(r.get("cpu_max") or "").replace('"',"").strip()
    if c=="M50" and "50000 100000" not in cm: errors.append(f"{rid}: M50 cpu.max inesperado: {cm!r}")
    if c=="M75" and "75000 100000" not in cm: errors.append(f"{rid}: M75 cpu.max inesperado: {cm!r}")
    if c in {"B","P50","P75","P100"} and "max 100000" not in cm: warnings.append(f"{rid}: cpu.max inesperado para {c}: {cm!r}")
say(f"Total de amostras de sistema: {total_sys}")

tick_files=glob.glob("ambiente/paper/data/tick-metrics/ticks-*.csv")
ticks=[]
for tf in tick_files:
    try:
        with open(tf,newline="",encoding="utf-8-sig") as f:
            rd=csv.DictReader(f); heads=set(rd.fieldnames or [])
            if not {"timestamp_utc","tick_number","tick_duration_ms","time_remaining_ms"}.issubset(heads): continue
            for x in rd:
                t=dt(x.get("timestamp_utc",""))
                try:
                    if t is not None: ticks.append((t,int(x["tick_number"]),float(x["tick_duration_ms"]),float(x["time_remaining_ms"]),tf))
                except Exception: warnings.append(f"Linha de tick malformada em {tf}")
    except Exception as e: warnings.append(f"Erro lendo ticks {tf}: {e}")
ticks.sort(key=lambda x:x[0])
say(f"Arquivos de ticks: {len(tick_files)}; linhas legíveis: {len(ticks)}")
if not ticks: errors.append("Nenhum registro de tick legível encontrado.")
else:
    ds=[x[2] for x in ticks]
    if any(x<0 or not math.isfinite(x) for x in ds): errors.append("Duração de tick negativa ou não finita.")
    p95=sorted(ds)[int(.95*(len(ds)-1))]
    say(f"Ticks globais: mediana={statistics.median(ds):.2f}ms; p95={p95:.2f}ms; máximo={max(ds):.2f}ms")
    for r in rows:
        a,b=dt(r.get("start_utc","")),dt(r.get("end_utc",""))
        if a is None or b is None: continue
        inside=[x for x in ticks if a<=x[0]<=b]
        span=inside[-1][0]-inside[0][0] if len(inside)>1 else 0
        say(f"  ticks {r.get('condition')}: {len(inside)} dentro da janela; cobertura={span:.1f}s")
        if len(inside)<500: warnings.append(f"{r.get('condition')}: apenas {len(inside)} ticks na janela.")
        if inside and max(x[2] for x in inside)>1000: warnings.append(f"{r.get('condition')}: tick acima de 1000ms.")
say("")
say(f"ERROS: {len(errors)}")
for x in errors: say("  FALHA: "+x)
say(f"AVISOS: {len(warnings)}")
for x in warnings: say("  AVISO: "+x)
if errors: say("RESULTADO: FALHOU; não iniciar --full ainda.")
elif warnings: say("RESULTADO: sem falhas bloqueantes detectadas, mas revisar avisos antes do --full.")
else: say("RESULTADO: passou sem erros nem avisos.")
PY

  echo
  echo "========== 3. LOGS DO MINECRAFT =========="
  if docker inspect so-noisy-neighbor-minecraft >/dev/null 2>&1; then
    docker inspect -f 'Minecraft: status={{.State.Status}} running={{.State.Running}} OOMKilled={{.State.OOMKilled}} exit={{.State.ExitCode}}' so-noisy-neighbor-minecraft
    docker logs --tail 300 so-noisy-neighbor-minecraft 2>&1 |
      grep -Ei "Can.t keep up|OutOfMemoryError|Watchdog|Full GC|To-space exhausted|Exception|ERROR|Done \(" |
      tail -n 100 || true
  else echo "AVISO: contêiner Minecraft não encontrado."; fi

  echo
  echo "========== 4. CONTÊINERES E CARGA =========="
  docker inspect -f '{{.Name}} status={{.State.Status}} running={{.State.Running}} OOMKilled={{.State.OOMKilled}}' \
    so-noisy-neighbor-minecraft so-noisy-neighbor-stress 2>&1 || true
  docker stats --no-stream so-noisy-neighbor-minecraft so-noisy-neighbor-stress 2>&1 || true

  echo
  echo "========== 5. PROCESSOS E LOCK =========="
  ps -eo pid,ppid,stat,etime,args | grep -E '[e]xecutar_experimento|[s]tress-ng' || true
  if flock -n /tmp/so-noisy-neighbor-experiment.lock -c true; then
    echo "OK: bloqueio livre."
  else echo "AVISO: bloqueio ocupado; verificar processos ativos."; fi
  echo
  echo "Fim da validação."
} 2>&1 | tee "$REPORT"

echo
echo "Relatório salvo em: $REPORT"
