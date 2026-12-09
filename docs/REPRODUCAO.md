# Reprodução dos experimentos

## 1. Duas formas de usar os artefatos

1. **Consultar a campanha publicada:** baixar `dados_suplementares_noisy_neighbor.zip` na GitHub Release. Isso permite inspecionar os 60 runs e os resultados derivados sem executar novamente o experimento.
2. **Executar uma nova campanha:** reconstruir o ambiente, restaurar o mundo-base e rodar os scripts. Isso gera uma campanha nova; não recria o estado histórico exato do host em 3/11/2026.

A campanha publicada é `full_20261103T010714Z`, concluída em 3 de novembro de 2026.

## 2. Ambiente de referência

| Componente | Configuração registrada |
|---|---|
| CPU | AMD Ryzen 7 5700G, 8 núcleos / 16 threads |
| Memória do host | 15 GiB |
| Sistema operacional | Ubuntu 26.04 LTS |
| Kernel | Linux 7.0.0-38-generic |
| Docker Engine / Compose | 29.7.2 / 5.4.0 |
| cgroups | v2, driver systemd |
| CPUs lógicos compartilhados | 0 e 1 |
| Java | OpenJDK 11.0.32.1 |
| Servidor | Paper git-Paper-416, Minecraft 1.16.4 |
| Heap | `-Xms2G -Xmx5G` |
| Memória dos contêineres Minecraft / stress | 7 GiB / 1 GiB |

Os dois contêineres compartilhavam o conjunto de CPUs lógicos 0 e 1. O trabalhador `stress-ng` não foi fixado individualmente ao mesmo CPU lógico da thread principal do Minecraft. A campanha não forçou contenção contínua no mesmo CPU lógico. A instrumentação eBPF planejada não foi coletada.

## 3. Pré-requisitos para uma nova execução

Use um host Linux com Docker Engine e Docker Compose, cgroups v2, Python 3, Java 11, Maven, `curl`, `unzip`, Git e acesso à internet para baixar a imagem Ubuntu usada pelo `Dockerfile.stress` e as dependências Maven.

Clone o repositório e execute os comandos a partir da raiz do projeto.

## 4. Preparar os arquivos grandes

### 4.1. Baixar o JAR exato do Paper

O arquivo `ambiente/paper/paper-build.json` registra a versão/build, a URL e o SHA-256 do Paper usado. No Linux:

```bash
curl -L --fail \
  -o ambiente/paper/paper-1.16.4-416.jar \
  https://fill-data.papermc.io/v1/objects/963268ed564ac7d2ec076463e921ffa09570235f587bbd1a4d91a23ca4264b66/paper-1.16.4-416.jar

echo '963268ed564ac7d2ec076463e921ffa09570235f587bbd1a4d91a23ca4264b66  ambiente/paper/paper-1.16.4-416.jar' | sha256sum -c -
```

O JAR não é versionado no Git.

### 4.2. Obter o mundo-base

Na página **Releases** do GitHub, baixe `FarmWorld-experimental-baseline.zip` da Release do projeto e coloque-o localmente em `release_assets/`. Depois extraia:

```bash
mkdir -p recursos/meterstick
unzip -q release_assets/FarmWorld-experimental-baseline.zip -d recursos/meterstick/
test -f recursos/meterstick/FarmWorld-experimental-baseline/level.dat
```

Use somente `FarmWorld-experimental-baseline`. Não use snapshots `FarmWorld-before-*`, `FarmWorld-damaged-first-run-*`, `FarmWorld-original`, `FarmWorld-teste-paper-1164` ou `world-paper-*`.

### 4.3. Preparar diretório local do Paper e EULA

O `compose.yaml` monta `ambiente/paper/data/` em `/data` dentro do contêiner. Esse diretório é gerado localmente e não entra no Git. Prepare o plugin e os arquivos iniciais:

```bash
mkdir -p ambiente/paper/data/plugins
printf 'eula=true\n' > ambiente/paper/data/eula.txt
printf 'level-name=world-farmworld-teste\n' > ambiente/paper/data/server.properties
```

A linha `eula=true` registra que o operador aceitou a EULA do Minecraft; leia e aceite os termos oficiais antes de executar o servidor. O nome do mundo (`world-farmworld-teste`) precisa corresponder ao caminho de destino usado pelo script de automação.

### 4.4. Construir o plugin de medição

O repositório contém o código-fonte Java e o `pom.xml`. Gere o JAR localmente:

```bash
mvn -f scripts/coleta/plugin-ticks/pom.xml clean package
cp scripts/coleta/plugin-ticks/target/tick-metrics.jar ambiente/paper/data/plugins/tick-metrics.jar
```

O JAR compilado fica dentro de `ambiente/paper/data/`, que é ignorado pelo Git.

## 5. Verificar e iniciar o ambiente

Execute o diagnóstico (somente leitura quanto às configurações do host; gera um relatório em `dados/diagnostico/`):

```bash
bash scripts/01_verificar_ambiente.sh
```

Construa a imagem do vizinho ruidoso e suba os contêineres:

```bash
docker compose -f ambiente/paper/compose.yaml build noisy-neighbor
docker compose -f ambiente/paper/compose.yaml up -d minecraft noisy-neighbor
```

Confirme que o Minecraft iniciou e que o plugin criou arquivos em `ambiente/paper/data/tick-metrics/`. Se o servidor não iniciar, confira os logs com `docker compose -f ambiente/paper/compose.yaml logs minecraft`.

## 6. Executar um piloto

```bash
bash scripts/coleta/executar_experimento_heap_safe.sh --pilot
```

O piloto executa uma repetição de cada condição, com aquecimento e medição reduzidos. Serve para verificar a automação, a restauração do mundo e a coleta. Não misture os dados do piloto com a campanha publicada e não os use como resultado do artigo.

## 7. Executar uma nova campanha completa

**Atenção:** este comando inicia 60 execuções novas. Cada execução tem 120 s de aquecimento, 420 s de medição e 10 s de intervalo. A duração nominal agregada é de aproximadamente 9 h 10 min, sem contar preparação, inicialização e restauração do mundo.

```bash
bash scripts/coleta/executar_experimento_heap_safe.sh --full
```

Os resultados serão criados em `resultados/automacao/full_<timestamp>/`, organizados em manifesto, CSVs de sistema, logs de stress, arquivos dos coletores e configurações. Não execute `--full` apenas para validar a campanha histórica já publicada.

Para validar uma campanha nova, passe sua pasta como argumento:

```bash
bash scripts/coleta/validar_full_60.sh resultados/automacao/full_<timestamp>
```

## 8. Dados da campanha publicada

Baixe `dados_suplementares_noisy_neighbor.zip` na GitHub Release. Verifique a integridade antes de extrair:

```bash
unzip -t dados_suplementares_noisy_neighbor.zip
sha256sum dados_suplementares_noisy_neighbor.zip
```

Compare o hash calculado com o arquivo de checksum anexado à mesma Release. O pacote contém o manifesto das 60 execuções, os 60 CSVs de ticks, CSVs de sistema, logs de `stress-ng`, configurações por execução e resultados derivados. Os 505.320 ticks do artigo correspondem somente aos registros dentro das janelas `start_utc` e `end_utc` do manifesto; não conte registros fora dessas janelas. Os CSVs de sistema totalizam 66.791 amostras.

## 9. Métricas e análise estatística

A unidade experimental é a execução, não cada tick isolado. As métricas por execução incluem média, mediana, desvio-padrão amostral, p95, p99, máximo, proporção de ticks acima de 50 ms e ISR. Para o ISR: `b = 50 ms`, `Ne = 8400` e `t0 = b`.

A análise do artigo aplica Friedman às seis condições usando a repetição como bloco (`n = 10`, `k = 6`), calcula `W` de Kendall e executa seis comparações pareadas planejadas por métrica com Wilcoxon bilateral e correção de Holm separadamente por métrica. Os resultados derivados estão em `tabelas/` e no pacote suplementar.

### 9.1. Recalcular e validar a análise estatística publicada

O repositório inclui `scripts/analise/validar_testes_estatisticos.py`. O programa lê o manifesto e os 60 CSVs de ticks do pacote suplementar, recorta cada arquivo pelos horários `start_utc` e `end_utc`, recalcula por execução a mediana, p95, p99, proporção de ticks acima de 50 ms e ISR, e compara essas métricas com `tabelas/metricas_por_execucao.csv`. Em seguida, recalcula Friedman, W de Kendall, as seis comparações pareadas planejadas por métrica e a correção de Holm.

Instale a dependência e coloque o ZIP suplementar em `release_assets/` (ou passe outro caminho com `--supplement`):

```bash
python3 -m pip install -r requirements-analise.txt
python3 scripts/analise/validar_testes_estatisticos.py
```

O relatório e os CSVs recalculados serão salvos em `resultados/validacao_estatistica/`. Para indicar explicitamente outro pacote suplementar:

```bash
python3 scripts/analise/validar_testes_estatisticos.py \
  --supplement /caminho/para/dados_suplementares_noisy_neighbor.zip
```

**Ressalva conhecida:** a validação reproduz as métricas por execução e os cinco testes globais de Friedman/Kendall W. Em uma comparação pareada da proporção de ticks acima de 50 ms (P50--M50), a enumeração exata dos sinais sobre os valores recalculados dos ticks resulta em W=17,5, p=0,333984 e p de Holm=0,333984, enquanto a tabela publicada registra W=18, p=0,375 e p de Holm=0,375. As duas versões permanecem não significativas a 5%; portanto, essa diferença não altera a interpretação nem a conclusão do artigo. O relatório sinaliza essa divergência, em vez de ocultá-la.

O programa valida a cadeia principal de métricas de ticks e inferência estatística. Ele não regenera automaticamente todas as figuras, tabelas descritivas ou o PDF LaTeX.

## 10. Limitações que devem permanecer documentadas

- Um único host e uma configuração específica de Paper/Java/Minecraft.
- O `stress-ng` compartilhou o cpuset 0,1, sem pinagem individual ao mesmo CPU da thread principal.
- Não houve coleta de `sched_wakeup`/`sched_switch` via eBPF.
- Não havia jogadores conectados; não foi medida latência ponta a ponta percebida por clientes.
- Os resultados não devem ser generalizados automaticamente para outros hosts, versões, servidores ou ambientes de nuvem.
