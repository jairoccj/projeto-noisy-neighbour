# Ambiente Paper

Esta pasta versiona apenas os elementos de configuração:

- `compose.yaml`: definição dos contêineres Minecraft e noisy neighbor;
- `Dockerfile.stress`: imagem que instala `stress-ng`;
- `paper-build.json`: metadados do Paper 1.16.4 build 416, incluindo URL e SHA-256 do JAR.

O JAR `paper-1.16.4-416.jar` é baixado separadamente. O diretório `data/` é criado localmente e também é ignorado, pois contém plugin compilado, mundo em execução, logs e caches.

Siga `../../docs/REPRODUCAO.md` para baixar/verificar o JAR, preparar `data/`, aceitar a EULA e construir o plugin.
