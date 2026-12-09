#!/usr/bin/env python3
"""Valida a cadeia de métricas por execução e testes estatísticos do projeto.

O script:
1. lê o manifesto e os 60 CSVs de ticks do ZIP suplementar;
2. recorta cada CSV pela janela start_utc/end_utc do manifesto;
3. recalcula mediana, p95, p99, proporção > 50 ms e ISR por execução;
4. compara essas métricas com tabelas/metricas_por_execucao.csv;
5. recalcula Friedman + Kendall W;
6. recalcula as seis comparações Wilcoxon pareadas planejadas por métrica,
   usando enumeração exata dos sinais (2^10 combinações) e correção de Holm;
7. compara os resultados calculados com as tabelas publicadas.

Dependência: scipy (para a função de sobrevivência qui-quadrado de Friedman).
O restante usa apenas a biblioteca padrão do Python.
"""
from __future__ import annotations

import argparse
import csv
import itertools
import math
import statistics
import sys
import zipfile
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, Iterable, List, Sequence, Tuple

try:
    from scipy.stats import chi2
except ImportError:
    print("ERRO: scipy não encontrado. Instale com: python3 -m pip install -r requirements-analise.txt", file=sys.stderr)
    raise SystemExit(2)

CONDITIONS = ["B", "P50", "P75", "P100", "M50", "M75"]
METRICS = ["median_ms", "p95_ms", "p99_ms", "isr", "over50_pct"]
LABELS = {
    "median_ms": "Mediana dos ticks",
    "p95_ms": "p95 dos ticks",
    "p99_ms": "p99 dos ticks",
    "isr": "ISR",
    "over50_pct": "Ticks > 50 ms",
}
PAIRS = [("B", "P50"), ("B", "P75"), ("B", "P100"),
         ("P50", "M50"), ("P75", "M75"), ("P100", "M75")]
EXPECTED_RUNS = 60
EXPECTED_PER_CONDITION = 10
EXPECTED_TICKS_TOTAL = 505_320
B_MS = 50.0
EXPECTED_TICKS = 8_400
DENOMINATOR_ISR = EXPECTED_TICKS * 2.0 * B_MS
TOL = {
    "median_ms": 2e-6,
    "p95_ms": 2e-6,
    "p99_ms": 2e-6,
    "isr": 1e-8,
    "over50_pct": 2e-7,
    "friedman_chi2": 2e-7,
    "p_value": 2e-12,
    "kendall_w": 2e-9,
    "wilcoxon_W": 1e-9,
    "mean_delta": 2e-6,
}


def parse_time(value: str) -> datetime:
    text = value.strip().replace("Z", "+00:00")
    dt = datetime.fromisoformat(text)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def read_csv_bytes(data: bytes) -> List[dict]:
    import io
    return list(csv.DictReader(io.StringIO(data.decode("utf-8-sig", errors="strict"))))


def read_csv_file(path: Path) -> List[dict]:
    with path.open("r", newline="", encoding="utf-8-sig") as f:
        return list(csv.DictReader(f))


def as_float(row: dict, field: str) -> float:
    value = row.get(field, "")
    if value is None or str(value).strip() == "":
        raise ValueError(f"campo vazio: {field}")
    result = float(value)
    if not math.isfinite(result):
        raise ValueError(f"valor não finito em {field}: {value}")
    return result


def percentile_linear(values: Sequence[float], q: float) -> float:
    """Percentil com interpolação linear (equivalente ao método linear do NumPy)."""
    if not values:
        raise ValueError("percentil sem observações")
    ordered = sorted(values)
    pos = (len(ordered) - 1) * q
    lo = math.floor(pos)
    hi = math.ceil(pos)
    if lo == hi:
        return ordered[lo]
    frac = pos - lo
    return ordered[lo] + (ordered[hi] - ordered[lo]) * frac


def calculate_tick_metrics(values: Sequence[float]) -> dict:
    if len(values) < 2:
        raise ValueError(f"janela com somente {len(values)} ticks")
    if any((not math.isfinite(v) or v < 0) for v in values):
        raise ValueError("tick duration inválido (não finito ou negativo)")

    adjusted = [max(B_MS, v) for v in values]
    previous = B_MS  # t_0 = b, conforme a definição documentada no artigo.
    jitter_sum = 0.0
    for current in adjusted:
        jitter_sum += abs(current - previous)
        previous = current

    return {
        "n_ticks": len(values),
        "mean_ms": math.fsum(values) / len(values),
        "median_ms": statistics.median(values),
        "sd_ms": statistics.stdev(values),
        "p95_ms": percentile_linear(values, 0.95),
        "p99_ms": percentile_linear(values, 0.99),
        "max_ms": max(values),
        "over50_pct": 100.0 * sum(v > B_MS for v in values) / len(values),
        "isr": jitter_sum / DENOMINATOR_ISR,
    }


def average_ranks(values: Sequence[float]) -> List[float]:
    order = sorted(range(len(values)), key=lambda i: values[i])
    ranks = [0.0] * len(values)
    start = 0
    while start < len(order):
        end = start + 1
        while end < len(order) and values[order[end]] == values[order[start]]:
            end += 1
        # ranks são 1-based; empate recebe a média do intervalo ocupado.
        rank = ((start + 1) + end) / 2.0
        for j in range(start, end):
            ranks[order[j]] = rank
        start = end
    return ranks


def friedman_test(values_by_rep: Dict[int, Dict[str, float]]) -> Tuple[float, float, float]:
    reps = sorted(values_by_rep)
    n = len(reps)
    k = len(CONDITIONS)
    if n < 2 or any(set(values_by_rep[r]) != set(CONDITIONS) for r in reps):
        raise ValueError("matriz incompleta para Friedman")

    rank_sums = {c: 0.0 for c in CONDITIONS}
    tie_term = 0.0
    for rep in reps:
        vals = [values_by_rep[rep][c] for c in CONDITIONS]
        ranks = average_ranks(vals)
        for c, rank in zip(CONDITIONS, ranks):
            rank_sums[c] += rank
        counts = Counter(vals)
        tie_term += sum(count ** 3 - count for count in counts.values() if count > 1)

    chi2_stat = (12.0 / (n * k * (k + 1))) * sum(v * v for v in rank_sums.values()) - 3.0 * n * (k + 1)
    correction = 1.0 - tie_term / (n * (k ** 3 - k))
    if correction <= 0:
        raise ValueError("correção de empates inválida em Friedman")
    chi2_stat /= correction
    p_value = float(chi2.sf(chi2_stat, k - 1))
    kendall_w = chi2_stat / (n * (k - 1))
    return chi2_stat, p_value, kendall_w


def wilcoxon_exact_paired(a: Sequence[float], b: Sequence[float]) -> Tuple[float, float, int]:
    """Wilcoxon bilateral exato por enumeração dos 2^n sinais.

    Diferenças zero são removidas (zero_method='wilcox'). Empates em |d| recebem
    postos médios. A enumeração mantém os empates e reproduz o p exato por
    permutação de sinais, em vez de depender do comportamento de uma versão SciPy.
    """
    diffs = [x - y for x, y in zip(a, b)]
    if len(diffs) != len(a) or len(a) != len(b):
        raise ValueError("vetores pareados com tamanhos diferentes")
    nonzero = [d for d in diffs if d != 0.0]
    if not nonzero:
        return 0.0, 1.0, 0

    ranks = average_ranks([abs(d) for d in nonzero])
    positive_sum = math.fsum(r for r, d in zip(ranks, nonzero) if d > 0)
    negative_sum = math.fsum(r for r, d in zip(ranks, nonzero) if d < 0)
    w_stat = min(positive_sum, negative_sum)

    n = len(ranks)
    total = math.fsum(ranks)
    extreme = 0
    total_assignments = 1 << n
    # Para cada atribuição de sinais, W=min(W+, W-). O teste bilateral
    # conta a massa com estatística tão extrema quanto a observada.
    for mask in range(total_assignments):
        w_plus = math.fsum(ranks[i] for i in range(n) if (mask >> i) & 1)
        w_minus = total - w_plus
        if min(w_plus, w_minus) <= w_stat + 1e-12:
            extreme += 1
    p_value = min(1.0, extreme / total_assignments)
    return w_stat, p_value, n


def holm_adjust(p_values: Sequence[float]) -> List[float]:
    m = len(p_values)
    order = sorted(range(m), key=lambda i: p_values[i])
    adjusted = [0.0] * m
    running = 0.0
    for rank, idx in enumerate(order):
        candidate = (m - rank) * p_values[idx]
        running = max(running, candidate)
        adjusted[idx] = min(1.0, running)
    return adjusted


def compare_value(errors: List[str], label: str, actual: float, expected: float, tol: float) -> None:
    if not math.isfinite(actual) or not math.isfinite(expected) or abs(actual - expected) > tol:
        errors.append(f"{label}: calculado={actual:.12g}; publicado={expected:.12g}; tolerância={tol:g}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Valida métricas brutas e testes estatísticos do experimento.")
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2],
                        help="raiz do repositório (padrão: detectada pelo caminho do script)")
    parser.add_argument("--supplement", type=Path, default=None,
                        help="ZIP dados_suplementares_noisy_neighbor.zip (padrão: release_assets/)")
    parser.add_argument("--output-dir", type=Path, default=None,
                        help="pasta dos relatórios (padrão: resultados/validacao_estatistica)")
    parser.add_argument("--stats-only", action="store_true",
                        help="recalcula os testes a partir de metricas_por_execucao.csv, sem abrir os ticks brutos")
    args = parser.parse_args()

    root = args.root.resolve()
    supplement = (args.supplement or (root / "release_assets/dados_suplementares_noisy_neighbor.zip")).resolve()
    output_dir = (args.output_dir or (root / "resultados/validacao_estatistica")).resolve()
    output_dir.mkdir(parents=True, exist_ok=True)

    errors: List[str] = []
    warnings: List[str] = []
    notes: List[str] = []
    checks: List[str] = []
    run_metrics_out: List[dict] = []
    friedman_out: List[dict] = []
    pairwise_out: List[dict] = []

    metrics_path = root / "tabelas/metricas_por_execucao.csv"
    friedman_path = root / "tabelas/testes_friedman_com_kendall_w.csv"
    pairwise_path = root / "tabelas/comparacoes_pareadas_holm.csv"
    if not metrics_path.is_file():
        errors.append(f"Tabela por execução ausente: {metrics_path}")
    if not friedman_path.is_file():
        errors.append(f"Tabela Friedman/Kendall W ausente: {friedman_path}")
    if not pairwise_path.is_file():
        errors.append(f"Tabela Wilcoxon/Holm ausente: {pairwise_path}")

    if errors:
        return finish(root, output_dir, notes, checks, errors, warnings, run_metrics_out, friedman_out, pairwise_out)

    run_rows = read_csv_file(metrics_path)
    published_friedman = {r["metric"]: r for r in read_csv_file(friedman_path)}
    published_pairs = {(r["metric"], r["comparison"]): r for r in read_csv_file(pairwise_path)}
    checks.append(f"Tabela métrica por execução: {len(run_rows)} linhas")

    if len(run_rows) != EXPECTED_RUNS:
        errors.append(f"Esperadas {EXPECTED_RUNS} métricas por execução; encontradas {len(run_rows)}")
    counts = Counter(r.get("condition", "") for r in run_rows)
    for c in CONDITIONS:
        if counts[c] != EXPECTED_PER_CONDITION:
            errors.append(f"Condição {c}: esperadas {EXPECTED_PER_CONDITION} linhas; encontradas {counts[c]}")

    by_run = {}
    values_by_metric: Dict[str, Dict[int, Dict[str, float]]] = {m: defaultdict(dict) for m in METRICS}
    for row in run_rows:
        rid = row.get("run_id", "")
        cond = row.get("condition", "")
        try:
            rep = int(row["repetition"])
        except Exception:
            errors.append(f"{rid}: repetição inválida")
            continue
        if rid in by_run:
            errors.append(f"run_id duplicado na tabela por execução: {rid}")
        by_run[rid] = row
        if cond not in CONDITIONS:
            errors.append(f"{rid}: condição desconhecida {cond!r}")
            continue
        if rep in values_by_metric[METRICS[0]] and cond in values_by_metric[METRICS[0]][rep]:
            errors.append(f"repetição/condição duplicada: {rep}/{cond}")
        for metric in METRICS:
            try:
                values_by_metric[metric][rep][cond] = as_float(row, metric)
            except Exception as exc:
                errors.append(f"{rid}: métrica {metric} inválida: {exc}")

    # Auditoria dos ticks brutos e recálculo das métricas por execução.
    if not args.stats_only:
        if not supplement.is_file():
            errors.append(f"ZIP suplementar não encontrado: {supplement}. Use --stats-only ou informe --supplement.")
        else:
            try:
                with zipfile.ZipFile(supplement, "r") as zf:
                    names = set(zf.namelist())
                    manifest_candidates = [n for n in names if n.endswith("/campanha/full_20261103T010714Z/manifest.csv")]
                    if len(manifest_candidates) != 1:
                        raise ValueError(f"manifesto da campanha não identificado unicamente: {manifest_candidates}")
                    prefix = manifest_candidates[0].rsplit("/campanha/", 1)[0]
                    manifest_rows = read_csv_bytes(zf.read(manifest_candidates[0]))
                    if len(manifest_rows) != EXPECTED_RUNS:
                        errors.append(f"Manifesto: esperadas 60 linhas; encontradas {len(manifest_rows)}")
                    manifest_by_run = {r["run_id"]: r for r in manifest_rows}
                    if len(manifest_by_run) != len(manifest_rows):
                        errors.append("Manifesto contém run_id duplicado")

                    # Confere se a tabela derivada que acompanha a Release é igual à do repo.
                    supplement_metric_candidates = [n for n in names if n.endswith("/analise/metricas_por_execucao.csv")]
                    if len(supplement_metric_candidates) == 1:
                        supplemental_rows = read_csv_bytes(zf.read(supplement_metric_candidates[0]))
                        supplemental_map = {r.get("run_id"): r for r in supplemental_rows}
                        if set(supplemental_map) != set(by_run):
                            errors.append("IDs de execução da tabela no ZIP diferem da tabela do repositório")
                        else:
                            for rid, local in by_run.items():
                                sup = supplemental_map[rid]
                                for field in ("condition", "repetition", "tick_file"):
                                    if str(local.get(field)) != str(sup.get(field)):
                                        errors.append(f"{rid}: {field} difere entre tabela do repo e ZIP suplementar")
                                for metric in METRICS:
                                    try:
                                        compare_value(errors, f"{rid}/{metric}/repo_vs_zip",
                                                      as_float(local, metric), as_float(sup, metric), TOL[metric])
                                    except Exception as exc:
                                        errors.append(f"{rid}: não foi possível comparar {metric} repo/ZIP: {exc}")
                    else:
                        errors.append("Tabela metricas_por_execucao.csv não encontrada unicamente dentro do ZIP")

                    total_ticks = 0
                    tick_files_seen = set()
                    manifest_counts = Counter(r.get("condition", "") for r in manifest_rows)
                    for rid, base_row in by_run.items():
                        mrow = manifest_by_run.get(rid)
                        if mrow is None:
                            errors.append(f"{rid}: não existe no manifesto suplementar")
                            continue
                        if str(mrow.get("condition")) != str(base_row.get("condition")) or str(mrow.get("repetition")) != str(base_row.get("repetition")):
                            errors.append(f"{rid}: condição/repetição diverge entre manifesto e tabela por execução")
                            continue
                        tick_file = base_row.get("tick_file", "")
                        if not tick_file or tick_file in tick_files_seen:
                            errors.append(f"{rid}: tick_file ausente ou duplicado: {tick_file!r}")
                            continue
                        tick_files_seen.add(tick_file)
                        raw_name = f"{prefix}/ticks/{tick_file}"
                        if raw_name not in names:
                            errors.append(f"{rid}: arquivo bruto não encontrado no ZIP: {tick_file}")
                            continue
                        try:
                            start = parse_time(mrow["start_utc"])
                            end = parse_time(mrow["end_utc"])
                            if end <= start:
                                raise ValueError("end_utc não posterior a start_utc")
                            raw_rows = read_csv_bytes(zf.read(raw_name))
                            selected_values: List[float] = []
                            selected_times: List[datetime] = []
                            selected_numbers: List[int] = []
                            raw_run_ids = set()
                            for raw in raw_rows:
                                timestamp = parse_time(raw["timestamp_utc"])
                                if start <= timestamp <= end:
                                    value = as_float(raw, "tick_duration_ms")
                                    tick_number = int(raw["tick_number"])
                                    selected_values.append(value)
                                    selected_times.append(timestamp)
                                    selected_numbers.append(tick_number)
                                    raw_run_ids.add(raw.get("run_id", ""))
                            if selected_times != sorted(selected_times):
                                errors.append(f"{rid}: timestamps de ticks fora de ordem")
                            if len(set(selected_times)) != len(selected_times):
                                errors.append(f"{rid}: timestamps duplicados na janela")
                            if len(selected_numbers) != len(set(selected_numbers)):
                                errors.append(f"{rid}: tick_number duplicado na janela")
                            if selected_numbers and selected_numbers != list(range(selected_numbers[0], selected_numbers[0] + len(selected_numbers))):
                                errors.append(f"{rid}: lacuna na sequência de tick_number dentro da janela")
                            if not selected_values:
                                errors.append(f"{rid}: nenhum tick na janela medida")
                                continue
                            calc = calculate_tick_metrics(selected_values)
                            # Para os testes estatísticos, use os valores recalculados
                            # diretamente dos ticks (precisão completa), não os valores
                            # arredondados a 8 casas da tabela publicada.
                            rep_num = int(base_row["repetition"])
                            cond_name = base_row["condition"]
                            for metric in METRICS:
                                values_by_metric[metric][rep_num][cond_name] = calc[metric]
                            total_ticks += len(selected_values)
                            expected_n = int(as_float(base_row, "n_ticks"))
                            if calc["n_ticks"] != expected_n:
                                errors.append(f"{rid}: n_ticks calculado={calc['n_ticks']}; tabela={expected_n}")
                            for metric in METRICS:
                                compare_value(errors, f"{rid}/{metric}", calc[metric], as_float(base_row, metric), TOL[metric])
                            # Métricas complementares ajudam a detectar origem/tabela trocada.
                            for metric in ("mean_ms", "sd_ms", "max_ms"):
                                if metric in base_row and str(base_row.get(metric, "")).strip():
                                    compare_value(errors, f"{rid}/{metric}", calc[metric], as_float(base_row, metric), 3e-6)
                            coverage = (selected_times[-1] - selected_times[0]).total_seconds() if len(selected_times) > 1 else 0.0
                            if coverage < 400.0:
                                errors.append(f"{rid}: cobertura de ticks curta: {coverage:.3f}s")
                            if len(selected_values) < 8000:
                                errors.append(f"{rid}: quantidade de ticks baixa: {len(selected_values)}")
                            run_metrics_out.append({
                                "run_id": rid,
                                "condition": base_row["condition"],
                                "repetition": base_row["repetition"],
                                "n_ticks_recalculated": calc["n_ticks"],
                                "coverage_s": f"{coverage:.6f}",
                                **{m: f"{calc[m]:.17g}" for m in METRICS},
                                "stored_tick_file": tick_file,
                            })
                        except Exception as exc:
                            errors.append(f"{rid}: falha ao auditar {tick_file}: {exc}")
                    checks.append(f"Arquivos de ticks auditados: {len(tick_files_seen)}")
                    checks.append(f"Total de ticks nas janelas: {total_ticks:,}".replace(",", "."))
                    if len(tick_files_seen) != EXPECTED_RUNS:
                        errors.append(f"Esperados 60 CSVs únicos de ticks; encontrados {len(tick_files_seen)}")
                    if total_ticks != EXPECTED_TICKS_TOTAL:
                        errors.append(f"Total de ticks esperado {EXPECTED_TICKS_TOTAL}; encontrado {total_ticks}")
                    for c in CONDITIONS:
                        if manifest_counts[c] != EXPECTED_PER_CONDITION:
                            errors.append(f"Manifesto: condição {c} tem {manifest_counts[c]} runs")
            except Exception as exc:
                errors.append(f"Falha ao ler/validar ZIP suplementar: {exc}")

    # Recalcula testes globais Friedman + Kendall W.
    for metric in METRICS:
        try:
            chi2_stat, p_value, kendall_w = friedman_test(values_by_metric[metric])
            friedman_out.append({
                "metric": metric,
                "chi2_recalculated": f"{chi2_stat:.12g}",
                "df": 5,
                "p_value_recalculated": f"{p_value:.12g}",
                "kendall_w_recalculated": f"{kendall_w:.12g}",
            })
            pub = published_friedman.get(metric)
            if pub is None:
                errors.append(f"Friedman: métrica {metric} ausente na tabela publicada")
            else:
                compare_value(errors, f"Friedman/{metric}/chi2", chi2_stat, as_float(pub, "chi2"), TOL["friedman_chi2"])
                compare_value(errors, f"Friedman/{metric}/p", p_value, as_float(pub, "p_value"), TOL["p_value"])
                if "kendall_w" in pub:
                    compare_value(errors, f"Friedman/{metric}/KendallW", kendall_w, as_float(pub, "kendall_w"), TOL["kendall_w"])
        except Exception as exc:
            errors.append(f"Friedman/{metric}: {exc}")

    # Recalcula seis comparações pareadas por métrica e corrige Holm por família.
    for metric in METRICS:
        local_rows = []
        try:
            for a_cond, b_cond in PAIRS:
                a = [values_by_metric[metric][rep][a_cond] for rep in range(1, EXPECTED_PER_CONDITION + 1)]
                b = [values_by_metric[metric][rep][b_cond] for rep in range(1, EXPECTED_PER_CONDITION + 1)]
                w_stat, p_raw, n_eff = wilcoxon_exact_paired(a, b)
                mean_a = math.fsum(a) / len(a)
                mean_b = math.fsum(b) / len(b)
                local_rows.append({
                    "metric": metric,
                    "label": LABELS[metric],
                    "comparison": f"{a_cond}--{b_cond}",
                    "mean_a": mean_a,
                    "mean_b": mean_b,
                    "delta_a_minus_b": mean_a - mean_b,
                    "W": w_stat,
                    "p_raw": p_raw,
                    "n_nonzero_pairs": n_eff,
                })
            adjusted = holm_adjust([r["p_raw"] for r in local_rows])
            for row, p_holm in zip(local_rows, adjusted):
                row["p_holm"] = p_holm
                pub = published_pairs.get((metric, row["comparison"]))
                if pub is None:
                    errors.append(f"Wilcoxon/Holm: comparação ausente: {metric}/{row['comparison']}")
                    continue
                row["published_W"] = as_float(pub, "W")
                row["published_p_raw"] = as_float(pub, "p_raw")
                row["published_p_holm"] = as_float(pub, "p_holm")
                row["p_holm_decision_recalculated"] = "significativo" if p_holm < 0.05 else "não significativo"
                row["p_holm_decision_published"] = "significativo" if as_float(pub, "p_holm") < 0.05 else "não significativo"
                pairwise_out.append({k: (f"{v:.17g}" if isinstance(v, float) else v) for k, v in row.items()})
                # Médias e diferenças devem coincidir; pequenos desvios em W/p podem
                # ocorrer quando empates numéricos mudam o método exato escolhido.
                for field in ("mean_a", "mean_b", "delta_a_minus_b"):
                    if abs(float(row[field]) - as_float(pub, field)) > TOL["mean_delta"]:
                        errors.append(f"Wilcoxon/{metric}/{row['comparison']}/{field}: média/diferença diverge")
                test_diffs = []
                for field, tolkey in (("W", "wilcoxon_W"), ("p_raw", "p_value"), ("p_holm", "p_value")):
                    actual = float(row[field])
                    expected = as_float(pub, field)
                    if abs(actual - expected) > TOL[tolkey]:
                        test_diffs.append(f"{field}: recalculado={actual:.12g}; publicado={expected:.12g}")
                if test_diffs:
                    decision_same = row["p_holm_decision_recalculated"] == row["p_holm_decision_published"]
                    suffix = "A decisão a 5% não muda." if decision_same else "ATENÇÃO: a decisão a 5% muda."
                    warnings.append(
                        f"Wilcoxon/Holm {metric}/{row['comparison']}: " + "; ".join(test_diffs) + ". " + suffix
                    )
        except Exception as exc:
            errors.append(f"Wilcoxon/Holm/{metric}: {exc}")

    checks.append(f"Métricas estatísticas auditadas: {len(METRICS)}")
    checks.append(f"Comparações pareadas recalculadas: {len(pairwise_out)}")
    if len(published_pairs) != len(METRICS) * len(PAIRS):
        errors.append(f"Tabela Wilcoxon/Holm deveria ter {len(METRICS)*len(PAIRS)} linhas; contém {len(published_pairs)}")

    return finish(root, output_dir, notes, checks, errors, warnings, run_metrics_out, friedman_out, pairwise_out)


def write_csv(path: Path, rows: List[dict]) -> None:
    if not rows:
        return
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)


def finish(root: Path, output_dir: Path, notes: List[str], checks: List[str], errors: List[str], warnings: List[str],
           run_metrics: List[dict], friedman: List[dict], pairwise: List[dict]) -> int:
    write_csv(output_dir / "metricas_recalculadas_por_execucao.csv", run_metrics)
    write_csv(output_dir / "friedman_kendall_recalculado.csv", friedman)
    write_csv(output_dir / "wilcoxon_holm_recalculado.csv", pairwise)

    lines = [
        "VALIDAÇÃO INDEPENDENTE DOS TESTES ESTATÍSTICOS — SO-NOISY-NEIGHBOR",
        f"Raiz do projeto: {root}",
        f"Saída: {output_dir}",
        "",
        "MÉTODO",
        "- Métricas por execução recalculadas dos CSVs brutos, nas janelas start_utc/end_utc do manifesto.",
        "- Percentis com interpolação linear; ISR com b=50 ms, Ne=8400 e t0=b.",
        "- Friedman em blocos (repetition), seguido de W de Kendall = chi2/[n(k-1)].",
        "- Wilcoxon pareado bilateral exato por enumeração de sinais; zeros removidos; empates com postos médios.",
        "- Holm aplicado separadamente às seis comparações planejadas de cada métrica.",
        "",
        "VERIFICAÇÕES",
    ] + [f"OK/INFO: {x}" for x in checks]
    lines += ["", f"AVISOS: {len(warnings)}"]
    lines += [f"AVISO: {x}" for x in warnings]
    lines += ["", f"ERROS: {len(errors)}"]
    lines += [f"ERRO: {x}" for x in errors]
    if errors:
        result = "FALHOU; corrija as divergências estruturais ou de métricas acima."
    elif warnings:
        result = "PASSOU COM RESSALVAS; dados e testes globais conferem, mas revise as divergências pareadas listadas."
    else:
        result = "PASSOU; métricas e testes coincidem com as tabelas publicadas."
    lines += ["", "RESULTADO: " + result]
    report = "\n".join(lines) + "\n"
    (output_dir / "relatorio_validacao_estatistica.txt").write_text(report, encoding="utf-8")
    print(report)
    print("Arquivos gerados:")
    print(f"  {output_dir / 'relatorio_validacao_estatistica.txt'}")
    print(f"  {output_dir / 'metricas_recalculadas_por_execucao.csv'}")
    print(f"  {output_dir / 'friedman_kendall_recalculado.csv'}")
    print(f"  {output_dir / 'wilcoxon_holm_recalculado.csv'}")
    return 1 if errors else 0


if __name__ == "__main__":
    raise SystemExit(main())
