# Scripts

Este diretório contém os fontes e scripts usados no projeto:

- `01_verificar_ambiente.sh`: diagnóstico do host, Docker, cgroups/PSI e ferramentas;
- `coleta/coletor_sistema.py`: coleta de métricas do sistema;
- `coleta/executar_experimento_heap_safe.sh`: automação das condições experimentais (`--pilot` e `--full`);
- `coleta/validar_full_60.sh`: validação estrutural de uma campanha completa;
- `coleta/validar_soak.sh`: validação do teste de estabilidade;
- `coleta/plugin-ticks/`: fonte Java, `pom.xml` e `plugin.yml` do plugin de medição;
- `analise/validar_testes_estatisticos.py`: recalcula métricas de ticks e valida Friedman, Kendall W, Wilcoxon e Holm a partir dos dados suplementares.

O JAR do plugin é gerado localmente pelo Maven e copiado para `ambiente/paper/data/plugins/tick-metrics.jar`. O mundo-base é obtido pela Release e extraído em `recursos/meterstick/FarmWorld-experimental-baseline/`.

Para a validação estatística, instale `requirements-analise.txt` na raiz e siga `docs/REPRODUCAO.md`.
