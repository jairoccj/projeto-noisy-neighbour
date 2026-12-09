# Como criar a GitHub Release e anexar os dados

Uma **Release** é uma publicação associada a uma tag (um marco de versão) do repositório. Ela não é outro repositório nem substitui o Git. Neste projeto, o código, artigo, gráficos, tabelas e documentação ficam no Git; os ZIPs grandes com os dados da campanha e o mundo-base ficam como arquivos para baixar na Release.

## 1. Preparar os assets no computador

Na raiz do projeto, os dois ZIPs e seus arquivos `.sha256.txt` já estão presentes em `release_assets/`. **Não é necessário gerá-los novamente.** Eles foram testados com `unzip -t` e os hashes conferem com os arquivos de checksum fornecidos.

Só se algum asset estiver ausente ou tiver sido substituído, gere novamente o ZIP do mundo-base a partir da pasta original correta:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\empacotar_mundo_base.ps1
```

O comando procura `recursos/meterstick/FarmWorld-experimental-baseline/level.dat`, cria `release_assets/FarmWorld-experimental-baseline.zip` e grava o SHA-256 correspondente. Não use snapshots `FarmWorld-before-*` ou mundos de teste.

No Linux, confira os arquivos antes do upload:

```bash
unzip -t release_assets/dados_suplementares_noisy_neighbor.zip
unzip -t release_assets/FarmWorld-experimental-baseline.zip
sha256sum release_assets/dados_suplementares_noisy_neighbor.zip release_assets/FarmWorld-experimental-baseline.zip
```

Compare o hash de cada ZIP com o respectivo arquivo `.sha256.txt`. Os ZIPs e arquivos de hash ficam ignorados pelo Git de propósito.

## 2. Publicar a Release pela interface do GitHub

1. Abra a página do repositório no GitHub.
2. Clique em **Releases**.
3. Clique em **Draft a new release**.
4. Em **Choose a tag**, digite `v1.0.0` e escolha **Create new tag: v1.0.0**.
5. Em **Target**, selecione `main`.
6. Em **Release title**, use `v1.0.0 - Artefatos finais do experimento`.
7. Na descrição, explique que a publicação contém os dados brutos/derivados da campanha `full_20261103T010714Z` e o mundo-base experimental usado para reprodução.
8. Na área de anexos (**Attach binaries by dropping them here or selecting them**), arraste estes arquivos da pasta `release_assets/`:
   - `dados_suplementares_noisy_neighbor.zip`;
   - `dados_suplementares_noisy_neighbor.zip.sha256.txt`;
   - `FarmWorld-experimental-baseline.zip`;
   - `FarmWorld-experimental-baseline.zip.sha256.txt`.
9. Confira se os quatro nomes aparecem na tela e clique em **Publish release**.
10. Copie a URL da Release publicada. Ela terá formato semelhante a `https://github.com/USUARIO/REPOSITORIO/releases/tag/v1.0.0`; use a URL real do seu repositório, não o exemplo.

A Release é criada a partir de uma tag Git; os anexos são arquivos adicionais para download, separados do histórico do código. Cada arquivo asset precisa ter menos de 2 GiB, limite muito acima dos arquivos deste projeto.

## 3. Inserir os links antes do primeiro push

Como o repositório remoto configurado neste projeto é `jairoccj/projeto-noisy-neighbour` e a tag planejada é `v1.0.0`, o endereço da Release é previsível:

`https://github.com/jairoccj/projeto-noisy-neighbour/releases/tag/v1.0.0`

O `main.tex` atualizado e o `README.md` já usam esse endereço planejado. Antes do primeiro commit, envie o `main.tex` ao Overleaf, recompile, baixe o PDF e substitua `artigo/artigo-final.pdf`. Depois regenere `CHECKSUMS.sha256`. O link ainda não abrirá até a Release existir, mas ficará ativo após a publicação.

## 4. Verificar depois da publicação

Após clicar em **Publish release**, abra o endereço acima e confirme que os quatro assets estão disponíveis. Teste o download de cada ZIP e compare seu SHA-256 com o arquivo `.sha256.txt` correspondente. Se o nome da tag ou o repositório mudar, atualize a seção 9 do artigo e o `README.md`, recompile o PDF e faça novo commit/push.
