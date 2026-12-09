# Inventário analisado e decisão do que versionar

O inventário da pasta original foi comparado com o ZIP `projeto-noisy-neighbour-1.zip` enviado para revisão.

## 1. Situação do ZIP atual

Os arquivos-fonte importantes já estão presentes no ZIP atual. Não é necessário copiá-los novamente:

- `scripts/01_verificar_ambiente.sh`;
- `scripts/coleta/coletor_sistema.py`;
- `scripts/coleta/executar_experimento_heap_safe.sh`;
- `scripts/coleta/validar_full_60.sh`;
- `scripts/coleta/plugin-ticks/pom.xml`;
- `scripts/coleta/plugin-ticks/src/main/java/br/projeto/tickmetrics/TickMetricsPlugin.java`;
- `scripts/coleta/plugin-ticks/src/main/resources/plugin.yml`;
- `ambiente/paper/compose.yaml`;
- `ambiente/paper/Dockerfile.stress`;
- `ambiente/paper/paper-build.json`.

O pacote de revisão tinha dois problemas de documentação/higiene: o `.gitignore` estava ausente embora fosse listado em `CHECKSUMS.sha256`; alguns READMEs diziam que os fontes ainda precisavam ser copiados, apesar de eles já estarem presentes.

## 2. Decisão por diretório

| Área | O que foi encontrado | Decisão |
|---|---|---|
| `scripts/` | Coletor Python, automação, plugin Java, validação, cópias `.bak`/`.backup`, `__pycache__` e `plugin-ticks/target` | Versionar fontes e scripts finais; excluir backups, `.pyc`, `target/` e JAR compilado |
| `ambiente/paper/` | Compose, Dockerfile, metadados Paper, JAR Paper de 45 MB, `.deb` e `data/` de runtime com caches, logs, CSVs e mundo em execução | Versionar Compose/Dockerfile/metadata; baixar JAR com URL/hash registrados; excluir `.deb` e `data/` gerado |
| `recursos/meterstick/` | Checkout `Meterstick-repo-oficial`, snapshots de mundos e `FarmWorld-experimental-baseline` | Não copiar checkout ou snapshots antigos; publicar somente o mundo-base como asset de Release |
| `resultados/` | Campanhas piloto/soak, campanhas anteriores, backups e a campanha definitiva `full_20261103T010714Z` | Distribuir os dados definitivos em pacote de Release; não versionar a pasta de resultados brutos |
| `dados/` | Diagnósticos antigos e saídas locais | Manter apenas README no Git; ignorar diagnósticos locais |

## 3. O que NÃO copiar para o Git

- `ambiente/paper/data/`: cache de Mojang/Paper, logs, CSVs de ticks, mundo e demais dados de runtime;
- `ambiente/paper/paper-1.16.4-416.jar` e `Minecraft.deb`;
- `recursos/meterstick/Meterstick-repo-oficial/`;
- `FarmWorld-before-*`, `FarmWorld-damaged-first-run-*`, `FarmWorld-original`, `FarmWorld-teste-paper-1164`, `world-backup-*`, `world-before-*` e `world-paper-*`;
- saídas de campanhas piloto/soak/calibração e backups em `resultados/`;
- `*.bak`, `*.backup`, `__pycache__/`, `*.pyc`, `plugin-ticks/target/` e JARs compilados;
- ZIPs e hashes de assets em `release_assets/`.

O `.gitignore` da raiz contém as regras para esses caminhos. O mundo-base continua necessário localmente e deve ser preservado, mas será distribuído pela Release.

## 4. Arquivos grandes fora do histórico Git

A GitHub Release deve conter:

1. `dados_suplementares_noisy_neighbor.zip` — pacote da campanha definitiva já fornecido;
2. `FarmWorld-experimental-baseline.zip` — gerar a partir da pasta local `recursos/meterstick/FarmWorld-experimental-baseline/` com `scripts/empacotar_mundo_base.ps1`;
3. arquivo(s) de checksum SHA-256 para verificar os ZIPs.

O JAR do Paper deve ser baixado conforme a URL e o checksum registrados em `ambiente/paper/paper-build.json`; não anexar nem versionar esse binário.

## 5. Limitação da análise

Não foi identificado um script autônomo para recalcular a partir dos dados brutos todas as estatísticas e tabelas do artigo (Friedman, Kendall W, Wilcoxon e Holm). Os dados derivados estão publicados em `tabelas/` e no pacote suplementar. Até que o script analítico seja incluído, documentar explicitamente essa limitação.
