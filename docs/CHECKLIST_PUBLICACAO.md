# Checklist de publicação

## Antes do primeiro commit/push

- [ ] Aplicar o `.gitignore` atualizado na raiz; confirmar que os ZIPs em `release_assets/` são ignorados.
- [ ] Enviar `artigo/main.tex` atualizado ao Overleaf (seção 9 com links do repositório/Release e ajuste de precisão na conclusão).
- [ ] Recompilar no Overleaf e baixar o PDF final atualizado.
- [ ] Substituir `artigo/artigo-final.pdf` pelo PDF exportado.
- [ ] Atualizar `README.md` com a URL planejada da Release `v1.0.0`.
- [ ] Regenerar `CHECKSUMS.sha256` após todas as alterações.
- [ ] Conferir `git status --short` e garantir que não aparecem `ambiente/paper/data/`, JARs, mundos expandidos, checkout Meterstick, outputs de campanha ou ZIPs de Release.
- [ ] Revisar configurações para não publicar senhas, RCON, IPs privados ou dados pessoais.
- [ ] Fazer commit e push da árvore final para `main`.

## Depois do primeiro push: GitHub Release

- [ ] Confirmar que o commit final está visível no GitHub.
- [ ] Conferir `unzip -t` e SHA-256 dos dois ZIPs em `release_assets/` (já verificados no pacote recebido; não regenerar sem necessidade).
- [ ] Criar a Release `v1.0.0`, com alvo `main`.
- [ ] Anexar os dois ZIPs e os dois arquivos `.sha256.txt`.
- [ ] Publicar e abrir o link da Release em uma janela anônima.
- [ ] Baixar os assets e conferir os hashes para validar o download público.
