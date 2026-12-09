# Validação estatística

`validar_testes_estatisticos.py` valida a cadeia principal de análise da campanha `full_20261103T010714Z`.

Ele reconstrói as métricas por execução diretamente dos 60 CSVs de ticks, aplicando as janelas do manifesto, e recalcula:

- mediana, p95 e p99 com interpolação linear;
- proporção de ticks acima de 50 ms;
- Instability Ratio (ISR), com `b=50 ms`, `Ne=8400` e `t0=b`;
- Friedman para seis condições em dez blocos e W de Kendall;
- seis comparações pareadas planejadas por métrica, Wilcoxon bilateral exato por enumeração de sinais e Holm.

## Execução

Na raiz do repositório, com o pacote suplementar da Release disponível em `release_assets/`:

```bash
python3 -m pip install -r requirements-analise.txt
python3 scripts/analise/validar_testes_estatisticos.py
```

Use `--supplement /caminho/arquivo.zip` para informar outro caminho e `--output-dir pasta/` para alterar a saída. Os relatórios são gerados em `resultados/validacao_estatistica/`, ignorada pelo Git.

O relatório esperado é `PASSOU COM RESSALVAS`: foi observada uma divergência pequena na comparação P50--M50 da proporção de ticks acima de 50 ms. A recomputação exata sobre os ticks resulta em W=17,5 e p=0,333984 (Holm=0,333984), enquanto a tabela arquivada informa W=18 e p=0,375 (Holm=0,375). Ambos os valores permanecem acima de 0,05, de modo que a decisão estatística não muda.

O programa não regenera os gráficos, as tabelas descritivas completas nem compila o artigo.
