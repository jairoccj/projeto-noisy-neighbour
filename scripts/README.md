# Scripts

Este diretório contém os fontes e scripts usados no projeto:

- `01_verificar_ambiente.sh`: diagnóstico do host, Docker, cgroups/PSI e ferramentas;
- `coleta/coletor_sistema.py`: coleta de métricas do sistema;
- `coleta/executar_experimento_heap_safe.sh`: automação das condições experimentais (`--pilot` e `--full`);
- `coleta/validar_full_60.sh`: validação estrutural de uma campanha completa;
- `coleta/plugin-ticks/`: fonte Java, `pom.xml` e `plugin.yml` do plugin de medição;

O JAR do plugin é gerado localmente pelo Maven e copiado para `ambiente/paper/data/plugins/tick-metrics.jar`. O mundo-base é obtido pela Release e extraído em `recursos/meterstick/FarmWorld-experimental-baseline/`.

Não versione `.bak`, `.backup`, `__pycache__`, arquivos `.pyc`, `plugin-ticks/target/`, JARs compilados ou dados de runtime. Consulte `../docs/REPRODUCAO.md` para a sequência completa.
