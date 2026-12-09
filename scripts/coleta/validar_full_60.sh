#!/usr/bin/env bash
set -Eeuo pipefail

# Copiar para scripts/coleta/ e executar:
# bash scripts/coleta/validar_full_60.sh
# ou informar outra pasta de resultados como primeiro argumento.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
RUN_DIR="${1:-resultados/automacao/full_20261103T010714Z}"
REPORT_DIR="$RUN_DIR/validacao"
mkdir -p "$REPORT_DIR"
REPORT="$REPORT_DIR/relatorio_full.txt"

python3 - "$RUN_DIR" "$REPORT" <<'PY'
import csv, glob, os, re, sys, math, statistics
from datetime import datetime

run_dir, report_path = sys.argv[1:]
project = os.getcwd()
expected = {"B", "P50", "P75", "P100", "M50", "M75"}
errors, warnings, notes = [], [], []
def say(s): notes.append(s)
def dt(s):
    try: return datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()
    except Exception: return None

def resolve(p):
    return p if os.path.isabs(p) else os.path.join(project, p)

manifest = os.path.join(run_dir, "manifest.csv")
say("VALIDAÇÃO DA CAMPANHA FULL SO-NOISY-NEIGHBOR")
say(f"Execução: {run_dir}")
say("")
if not os.path.isdir(run_dir):
    errors.append(f"Pasta da execução não encontrada: {run_dir}")
elif not os.path.isfile(manifest):
    errors.append("manifest.csv ausente")
else:
    with open(manifest, newline="", encoding="utf-8-sig") as f:
        rd = csv.DictReader(f); rows = list(rd); headers = rd.fieldnames or []
    say(f"Execuções no manifesto: {len(rows)}")
    required = {"run_id","repetition","condition","warmup_s","measurement_s","start_utc","end_utc","system_csv","stress_log","cpu_max"}
    missing = required - set(headers)
    if missing: errors.append("Colunas ausentes: " + ", ".join(sorted(missing)))
    if len(rows) != 60: errors.append(f"Esperadas 60 execuções, encontradas {len(rows)}")
    counts = {c: sum(r.get("condition") == c for r in rows) for c in sorted(expected)}
    say("Distribuição por condição: " + ", ".join(f"{k}={v}" for k,v in counts.items()))
    for c,n in counts.items():
        if n != 10: errors.append(f"Condição {c}: esperadas 10 repetições, encontradas {n}")
    for c in expected:
        reps = sorted(int(r["repetition"]) for r in rows if r.get("condition") == c and str(r.get("repetition","")).isdigit())
        if reps != list(range(1,11)): errors.append(f"Condição {c}: sequência de repetições incompleta: {reps}")

    system_total = 0
    tick_windows = []
    for r in rows:
        rid, c = r.get("run_id","?"), r.get("condition","?")
        a,b = dt(r.get("start_utc","")), dt(r.get("end_utc",""))
        if a is None or b is None: errors.append(f"{rid}: timestamps inválidos")
        else:
            dur = b-a
            if not 410 <= dur <= 435: warnings.append(f"{rid}: janela {dur:.1f}s, esperado aproximadamente 420s")
            tick_windows.append((a,b,c,rid))
        if r.get("warmup_s") != "120" or r.get("measurement_s") != "420":
            errors.append(f"{rid}: aquecimento/medição diferentes de 120/420s")

        sf = resolve(r.get("system_csv", ""))
        if not os.path.isfile(sf):
            errors.append(f"{rid}: CSV de sistema ausente")
        else:
            try:
                with open(sf, newline="", encoding="utf-8-sig") as f:
                    rd = csv.DictReader(f); data = list(rd); fields = rd.fieldnames or []
                n = len(data); system_total += n
                if n < 700: warnings.append(f"{rid}: somente {n} amostras de sistema")
                tcol = next((x for x in ("timestamp_utc","timestamp","time_utc","datetime") if x in fields), None)
                if tcol:
                    times = [dt(x.get(tcol,"")) for x in data]
                    times = [x for x in times if x is not None]
                    gaps = [y-x for x,y in zip(times,times[1:])]
                    if gaps and max(gaps) > 1.5: warnings.append(f"{rid}: maior intervalo de amostragem {max(gaps):.2f}s")
                    if gaps and min(gaps) < 0: errors.append(f"{rid}: timestamps do CSV fora de ordem")
                else: warnings.append(f"{rid}: coluna de timestamp não encontrada")
            except Exception as e: errors.append(f"{rid}: erro lendo CSV de sistema: {e}")

        lf = resolve(r.get("stress_log", ""))
        if not os.path.isfile(lf): errors.append(f"{rid}: log de stress ausente")
        elif c != "B":
            txt = open(lf, encoding="utf-8", errors="replace").read().lower()
            if "successful run completed" not in txt: warnings.append(f"{rid}: stress-ng não contém confirmação de conclusão bem-sucedida")

        cm = (r.get("cpu_max") or "").replace('"', '').strip()
        if c == "M50" and "50000 100000" not in cm: errors.append(f"{rid}: cpu.max de M50 inesperado: {cm!r}")
        elif c == "M75" and "75000 100000" not in cm: errors.append(f"{rid}: cpu.max de M75 inesperado: {cm!r}")
        elif c in {"B","P50","P75","P100"} and "max 100000" not in cm: warnings.append(f"{rid}: cpu.max de {c} inesperado: {cm!r}")

    say(f"Total de amostras nos CSVs de sistema: {system_total}")

    # Tick CSVs são gerados pelo plugin em cada inicialização do servidor.
    tick_files = sorted(glob.glob("ambiente/paper/data/tick-metrics/ticks-*.csv"))
    ticks = []
    bad_tick_rows = 0
    for tf in tick_files:
        try:
            with open(tf, newline="", encoding="utf-8-sig") as f:
                rd = csv.DictReader(f); fields = set(rd.fieldnames or [])
                if not {"timestamp_utc","tick_duration_ms"}.issubset(fields): continue
                for x in rd:
                    t = dt(x.get("timestamp_utc", ""))
                    try:
                        v = float(x.get("tick_duration_ms", ""))
                        if t is not None and math.isfinite(v) and v >= 0: ticks.append((t,v,tf))
                        else: bad_tick_rows += 1
                    except Exception: bad_tick_rows += 1
        except Exception as e: warnings.append(f"Erro lendo ticks {tf}: {e}")
    say(f"Arquivos de ticks encontrados: {len(tick_files)}; registros legíveis: {len(ticks)}")
    if len(tick_files) < 60: warnings.append(f"Foram encontrados {len(tick_files)} arquivos de ticks; esperado aproximadamente 60 (um por inicialização)")
    if not ticks: errors.append("Nenhum registro de tick legível encontrado")
    if bad_tick_rows: warnings.append(f"Linhas de tick inválidas: {bad_tick_rows}")

    by_cond = {c: [] for c in expected}
    for a,b,c,rid in tick_windows:
        inside = [v for t,v,_ in ticks if a <= t <= b]
        span = None
        if inside:
            ts = [t for t,v,_ in ticks if a <= t <= b]
            span = max(ts) - min(ts) if len(ts)>1 else 0
        by_cond.setdefault(c, []).extend(inside)
        if len(inside) < 500: warnings.append(f"{rid}: somente {len(inside)} ticks na janela de medição")
        if span is not None and span < 400: warnings.append(f"{rid}: cobertura temporal de ticks de apenas {span:.1f}s")
    for c in sorted(expected):
        vals = by_cond.get(c, [])
        if vals:
            p95 = sorted(vals)[int(.95*(len(vals)-1))]
            say(f"Ticks {c}: {len(vals)} registros; mediana={statistics.median(vals):.2f}ms; p95={p95:.2f}ms; máximo={max(vals):.2f}ms")
        else: say(f"Ticks {c}: nenhum registro localizado nas janelas")

# Sumário dos logs GC, sem transformar ticks lentos em falha de coleta.
gc_files = sorted(glob.glob("ambiente/paper/data/logs/gc-*.log*"))
full_gc = to_space = 0
max_after = 0
for gf in gc_files:
    try:
        txt = open(gf, encoding="utf-8", errors="replace").read()
        full_gc += len(re.findall(r"Pause Full", txt))
        to_space += txt.count("To-space exhausted")
        for m in re.finditer(r"\b\d+M->(\d+)M\(\d+M\)", txt): max_after = max(max_after, int(m.group(1)))
    except Exception: pass
say("")
say(f"Logs de GC encontrados: {len(gc_files)}")
say(f"Eventos Full GC: {full_gc}; eventos To-space exhausted: {to_space}; maior heap após GC observada: {max_after} MB")
if not gc_files: warnings.append("Nenhum log de GC encontrado no caminho esperado")
if to_space: warnings.append(f"Foram encontrados {to_space} eventos To-space exhausted nos logs GC desta campanha")

say("")
say(f"ERROS: {len(errors)}")
for x in errors: say("ERRO: " + x)
say(f"AVISOS: {len(warnings)}")
for x in warnings: say("AVISO: " + x)
if errors: say("RESULTADO: FALHOU na validação estrutural")
elif warnings: say("RESULTADO: dados coletados; revisar avisos antes da análise")
else: say("RESULTADO: passou sem erros nem avisos")

with open(report_path, "w", encoding="utf-8") as f:
    f.write("\n".join(notes) + "\n")
print("\n".join(notes))
print(f"\nRelatório salvo em: {report_path}")
PY
