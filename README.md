# Noisy Neighbor em Servidor Minecraft Containerizado

Repositório do projeto de Sistemas Operacionais que avalia competição por CPU causada por um contêiner `stress-ng` sobre um servidor Paper/Minecraft e examina quotas de CPU por `cgroups v2`.

## Entregáveis

- **Artigo final:** [`artigo/artigo-final.pdf`](artigo/artigo-final.pdf).
- **Projeto LaTeX/Overleaf:** [`artigo/`](artigo/), incluindo `main.tex`, bibliografia, estilos SBC e figuras usadas no PDF.
- **Código:** [`scripts/`](scripts/) e configurações Docker em [`ambiente/paper/`](ambiente/paper/).
- **Gráficos e tabelas:** figuras em `artigo/figuras/` e tabelas/CSVs derivados em [`tabelas/`](tabelas/).
- **Documentação de reprodução:** [`docs/REPRODUCAO.md`](docs/REPRODUCAO.md).
- **Dados da campanha:** disponibilizados como assets da GitHub Release, não no histórico Git.

## Campanha experimental definitiva

A campanha `full_20261103T010714Z` foi executada em 3 de novembro de 2026: seis condições, dez repetições por condição, 120 s de aquecimento e 420 s de medição. Foram contabilizados 505.320 registros de ticks nas janelas de medição e 66.791 amostras do sistema.

O estudo não confirmou degradação generalizada das durações típicas dos ticks sob a carga sintética nem benefício consistente das quotas para a aplicação. A quota controlou o consumo do contêiner vizinho, mas não demonstrou melhoria consistente para o servidor. As limitações sobre afinidade individual de CPU e ausência de rastreamento eBPF estão descritas no artigo.

## Estrutura

```text
.
├── README.md
├── .gitignore
├── CHECKSUMS.sha256
├── artigo/          # PDF final, fonte LaTeX, bibliografia, estilos e figuras
├── ambiente/paper/  # Compose, Dockerfile e metadados da versão Paper
├── scripts/         # coleta, automação, validação e plugin Paper
├── tabelas/         # dados derivados e tabelas usadas no artigo
├── docs/            # reprodução, inventário, checklist e instrução de Release
├── recursos/        # mundo-base obtido separadamente na Release
├── dados/           # diagnósticos locais; resultados completos na Release
└── resultados/      # saídas de execuções futuras; não versionadas
```

## Dados e mundo-base

Depois de publicada a Release `v1.0.0`, baixe nela os assets:

- `dados_suplementares_noisy_neighbor.zip`: manifesto, dados brutos de ticks/sistema/stress, configurações por execução e resultados derivados da campanha definitiva.
- `FarmWorld-experimental-baseline.zip`: mundo-base necessário para preparar uma nova execução experimental.
- `SHA256SUMS.txt` (ou os arquivos `.sha256.txt`): hashes para verificar os ZIPs baixados.

O diretório `release_assets/` contém localmente os arquivos que serão anexados à Release. Eles são intencionalmente ignorados pelo Git. Consulte [`docs/CRIAR_RELEASE_GITHUB.md`](docs/CRIAR_RELEASE_GITHUB.md).

**Link da Release (tag planejada `v1.0.0`):** https://github.com/jairoccj/projeto-noisy-neighbour/releases/tag/v1.0.0. O endereço ficará ativo assim que a Release for publicada.

## Reprodução

Leia [`docs/REPRODUCAO.md`](docs/REPRODUCAO.md) antes de preparar o ambiente. O modo `--pilot` executa um piloto curto. O modo `--full` inicia uma nova campanha de 60 execuções e leva aproximadamente 9 h 10 min, sem contar preparação. Não execute `--full` para validar os dados históricos já publicados.

## Limite da reprodução analítica

O repositório contém os dados brutos da campanha e as tabelas/CSVs derivados apresentados no artigo. O inventário não identificou um script independente que regenere automaticamente todas as métricas e testes estatísticos (Friedman, Wilcoxon e Holm) a partir dos CSVs brutos. Portanto, não se afirma que toda a cadeia de análise esteja automatizada; essa limitação está registrada na documentação.
