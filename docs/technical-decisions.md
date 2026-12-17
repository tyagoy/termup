# Decisões técnicas

Arquitetura, estado, persistência, bibliotecas, protocolos internos, testes e
build. Cada item tem um identificador `TD-xx`.

---

## 1. Stack, build e release

### TD-01 — Flutter Desktop e versão fixada
- App em Flutter Desktop (Linux principal; suporte a Windows e macOS).
- Flutter **3.41.9** fixado no workflow de release. Motivo: o stable 3.50 marca
  `material.dart` como deprecado e falha no `flutter analyze`.
- Dart 3 (recursos como switch expressions, records, `unawaited`).
- `flutter analyze` deve ficar limpo; `flutter test` deve passar.

### TD-02 — Dependências principais
| Pacote | Uso |
| --- | --- |
| `xterm3` | Emulação VT100/ANSI e `TerminalView`; links OSC 8 e URLs do buffer detectados via `hyperlinkAt`/`urlAt`. |
| `flutter_pty` | PTY real (bash/zsh/powershell) com resize. |
| `path` | Manipulação de caminhos. |
| `window_manager` | Título da janela nativa. |
| `file_selector` | Importação de fontes/temas. |
| `flutter_markdown_plus` | Renderização de Markdown (substituiu `flutter_markdown`, deprecado). |
| `re_editor` + `re_highlight` | Editor somente leitura com syntax highlighting. |
| `mpv_kit` + `mpv_kit_video` | Reprodução de vídeo (libmpv via FFI + plugin de textura). |
| `flutter_svg` | Ícones vetoriais Git e Docker. |
| `yaml` | Parsing de `compose.yaml` e validação de YAML. |
| `yaml_edit` | Edição cirúrgica do YAML preservando comentários/formatação. |
| `dartssh2` | Cliente SSH/SFTP direto para workspaces SSH (shell, exec, SFTP, `known_hosts`). |
| `asn1lib` / `pointycastle` / `pinenacl` | Parsing ASN.1 e criptografia para chaves PEM (PKCS#8/PBES2, PEM legado, Ed25519). |

### TD-03 — Workflow de release Linux
- Arquivo: `.github/workflows/release-linux.yml`.
- Gatilhos: push de tags `v*` e `workflow_dispatch`.
- Runner `ubuntu-latest`; instala `clang`, `cmake`, `ninja-build`, `pkg-config`,
  `libgtk-3-dev`, `liblzma-dev`, `libstdc++-12-dev`.
- Passos: `flutter pub get`, `flutter analyze`, `flutter test`,
  `flutter build linux --release`, empacota `termup-${tag}-linux-x64.tar.gz`,
  gera `SHA256SUMS` e publica com `softprops/action-gh-release@v2`.
- Releases publicadas: `v1.0.0` e `v1.1.0` (assets `.tar.gz` e `SHA256SUMS`).
- Aviso conhecido: Node 20 deprecado na action de release (não falha o build).

### TD-04 — Empacotamento e integração Linux
- `tool/install_linux.sh` copia o bundle para `~/.local/opt/termup`, cria link
  em `~/.local/bin/termup`, instala `com.termup.termup.desktop`, ícones em
  `~/.local/share/icons/hicolor` e a extensão Nautilus em
  `~/.local/share/nautilus-python/extensions`.
- App ID: `com.termup.termup` (necessário para associar janela e ícone no
  GNOME/Wayland).
- Extensão Nautilus em Python (`linux/nautilus-python/termup.py`).
- CLI: `--directory <caminho>` e caminhos posicionais (`lib/cli.dart`).

---

## 2. Estado, workspace e navegação

### TD-05 — Modelo de workspace por aba
- `_TerminalTab` em `lib/main.dart` contém:
  - `TerminalController controller`;
  - `String directory` (fonte da verdade do caminho);
  - `String lastObservedDirectory` (último cwd observado no controller);
  - `WorkspaceView view` (`terminal` | `explorer`);
  - estado dos mini apps: `_DrawerKind? toolDrawer` (`scripts` | `options`),
    `bool toolDrawerOpen`, `bool gitOverlayOpen`, `String gitOverlayPath`,
    `bool dockerOverlayOpen`, `String dockerOverlayPath`.
- Não há biblioteca de state management externa: `StatefulWidget` + `setState`
  + `ChangeNotifier` (stores) + `ListenableBuilder` para tema.
- `TerminalController` continua sendo `ChangeNotifier`; `_TerminalPageState`
  escuta todos os controllers (`_onShellChanged`).

- Links no terminal: `lib/terminal_link.dart` centraliza a detecção de links OSC 8 e URLs do buffer (`hyperlinkAt`/`urlAt`), o intervalo de células e a normalização do URI (`www.` → `https://`, apenas `http`, `https` e `mailto`). `TerminalView.onTapUp` abre o alvo externamente via `Process.start` destacado (`xdg-open`/`open`/`cmd start`); `onHover`/`onExit` criam um `TerminalUnderline` no intervalo do link e alternam o `mouseCursor` para `click` enquanto o ponteiro está sobre ele.

### TD-06 — Sincronização de diretório sem sobrescrita defasada
- O workspace é a fonte da verdade da UI, mas o shell pode mudar de diretório.
- `_onShellChanged` compara `controller.currentDirectory` com
  `tab.lastObservedDirectory`:
  - só aceita atualização quando o cwd do controller realmente mudou;
  - se `cwd != tab.directory`, atualiza `tab.directory` e persiste.
- Isso evita que uma leitura antiga do controller sobrescreva uma navegação
  recém-feita no explorador.
- Navegação no explorador (`_navigateWorkspace`): atualiza `tab.directory`,
  chama `controller.changeDirectory(path)` (digita `cd -- 'path'` no shell),
  persiste e atualiza o título da janela.
- Ao selecionar aba ou entrar no explorador, `_syncWorkspaceFromShell` roda em
  background: em SSH usa `resolveCurrentDirectoryFromShell()` (`pwd -P`); local
  usa `resolveCurrentDirectory()` (`/proc/<pid>/cwd` ou `lsof`).
- `TerminalController.restart({String? directory})` permite reiniciar o shell
  no diretório do workspace; se o diretório não existir localmente, `_spawn`
  cai para a home.

### TD-07 — `FilesDrawer` controlado
- `FilesDrawer` recebe `path` e `onNavigate` (além de `controller`, `visible`,
  `onClose`, `onOpenGit`, `onOpenDocker`, `filesSettings`,
  `onFilesSettingsChanged`, `favoritesStore` opcional).
- Não é mais dono do caminho: `_openFolder(path)` chama `widget.onNavigate(path)`
  (exceto quando o caminho é o mesmo, caso em que apenas recarrega).
- `didUpdateWidget` detecta mudança de `path` ou `controller` e recarrega.
- Em `main.dart`, o explorador é montado com `key: ValueKey(controller)` para
  resetar o estado interno ao trocar de aba.
- O estado de layout/ocultos vem de `settings.json` via `FilesSettings`.

### TD-08 — mini apps: overlays em Stack vs rotas
- Overlays **dentro da Stack raiz do `TerminalPage`** (não são rotas): GitGUI,
  Docker Compose, drawer de Automações e drawer de Opções. A Stack raiz envolve
  a `Column` que contém `_TabBar` + conteúdo, então os overlays e o scrim ficam
  acima da barra de abas e cobrem a altura total da janela (top: 0, bottom: 0).
- Rotas `showGeneralDialog` (visualizadores, Área de transferência, Conexões
  SSH, drawers internos) ficam no Navigator acima do Scaffold e também cobrem a
  barra de abas — todos os drawers seguem o mesmo padrão (BR-40).
  - Usam `AnimatedPositioned` + `AnimatedOpacity` + scrim `GestureDetector`, com
    `IgnorePointer`/`ExcludeFocus` quando fechados, e ficam montados por aba (se
    já abertos antes).
  - Automações e Opções usam o mesmo esquema de painel lateral deslizante.
- **Rotas** (`showGeneralDialog` + `SlideTransition` da direita):
  - visualizadores Markdown, código e imagem;
  - editor de serviço do Docker (drawer de até 720 px);
  - drawer de detalhes de branch do GitGUI.
- **Regra crítica:** widgets renderizados como overlay em Stack **não podem**
  chamar `Navigator.of(context).pop()` para fechar, pois isso fecha a rota raiz
  do app. Devem receber `onClose` (ex.: `DockerDrawer.onClose` →
  `_closeDockerOverlay`). Rotas realmente abertas com `showGeneralDialog` podem
  usar `Navigator.pop`.
- Cada overlay/drawer tem `FocusNode` próprio (`_drawerFocus`,
  `_gitOverlayFocus`, `_dockerOverlayFocus`, `_explorerFocus`,
  `_terminalFocus`); `_focusActiveSurface` decide o foco conforme estado da aba
  ativa.
- `Escape`: fecha overlay mais ao topo (Docker → GitGUI → drawer → explorador →
  terminal). `CallbackShortcuts` e `_handleTerminalKey` cobrem o caminho.

### TD-09 — Persistência de workspaces (`workspace_store.dart`)
- Arquivo: `~/.config/termup/workspaces.json`.
- Esquema:
  ```json
  {
    "version": 1,
    "active": 0,
    "tabs": [
      {"directory": "/home/user/projeto", "view": "explorer"},
      {"directory": "/home/user", "view": "terminal"}
    ]
  }
  ```
- `WorkspaceTabState` (`directory`, `view`, opcionais `sshConnectionId` e
  `sshConnectionName`), `WorkspaceSnapshot` (`tabs`, `active`); `fromJson`
  ignora abas inválidas (diretório vazio), desconhecido vira `terminal` e
  `active` é limitado ao intervalo válido. Abas SSH restauram desconectadas
  (sem reconectar automaticamente).
- Carregado em `main()` antes de `runApp` e passado a `TermupApp`/`TerminalPage`.
- Escrita atômica (`workspaces.json.tmp` → rename) e **serializada** por uma
  fila (`_pending`) para impedir concorrência entre saves rápidos.
- Escrita é best-effort (falha não derruba o app).
- `_persistWorkspaces` é chamado em criação/fechamento/seleção de aba, troca de
  modo, navegação do explorador e quando o cwd do shell altera o diretório.
- `_validDirectory` substitui diretórios inexistentes locais pela home.
- Diretórios de CLI são adicionados como novas abas após as restauradas.

### TD-10 — Persistência de configurações (`settings_store.dart`)
- Arquivo: `~/.config/termup/settings.json`, `version: 1`.
- Modelo:
  - `TerminalSettings`: `colorScheme`, `fontFamily`, `fontSize` (10–32),
    `shell`, `importedFonts`.
  - `InterfaceSettings`: `themeId` (`dark` | `light` | `custom`) e
    `customTheme`.
  - `FilesSettings`: `showHidden` (bool) e `layout` (`inline` | `list`).
  - `TermupSettings`: agrupa os três; `normalized()` valida valores.
- `SettingsStore` é `ChangeNotifier`; `save` normaliza, grava em `.tmp` e faz
  rename, apaga arquivos de fontes removidas e notifica.
- Outros arquivos de dados:
  - `favorites.json` — lista `[{name, path}]` (semeadura na primeira execução);
  - `scripts.json` — catálogo de automações (`version`, `scripts`);
  - `fonts/` — fontes importadas.

---

## 3. Terminal, PTY e shell

### TD-11 — Controle de terminal
- `TerminalController` (`lib/terminal_controller.dart`) encapsula
  `xterm.Terminal` + transporte local (`Pty`/`flutter_pty`) ou SSH
  (`SSHSession` de `dartssh2`).
- `start()`/`_spawn()`: escolhe shell configurado ou padrão do sistema, inicia o
  pty em `_currentDirectory` (fallback home), liga `onOutput`/`onResize` e
  `exitCode`.
- `restart({directory})`: mata pty atual, limpa estado, redesenha linha e inicia
  novo shell.
- `write`/`changeDirectory`:
  - POSIX: `cd -- 'caminho'` (aspas simples escapadas com `'\''`);
  - Windows: `Set-Location -LiteralPath '...'`.
- `runShellCommand`/silent command usa marcadores únicos
  `__TERMUP_START_*__` / `__TERMUP_END_*__`, fila serializada e detecção de
  prompt; evita digitar em programas interativos (REPL, pager, etc.) com
  backoff quando o `pwd` não retorna.

### TD-12 — Descoberta de `pwd` e sessões remotas
- Local:
  - Linux: `readlink /proc/<pid>/cwd`;
  - macOS: `lsof -a -p <pid> -d cwd -Fn`;
  - Windows: OSC 7 emitido pelo prompt PowerShell (integrado no startup).
- Remoto por shell: detectado por processos filhos do shell (`ssh`, `autossh`,
  `mosh`, `telnet`) via `/proc/<pid>/task/<pid>/children`, com cache de 2 s;
  variável `TERMUP_FORCE_SHELL_FILES=1` força modo remoto (testes).
- SSH direto: `TerminalController.isDirectSsh` é verdadeiro quando há um
  `SshSession`; o transporte do terminal vira um canal `shell` SSH com PTY, e
  `isRemoteShell()` retorna verdadeiro sem usar `/proc`.
- Em sessão remota:
  - `resolveCurrentDirectoryFromShell()` executa `pwd -P` pelo pty;
  - após cada prompt, `_scheduleCwdRefresh` (debounce 300 ms) consulta `pwd -P`
    para acompanhar `cd`/SSH/scripts, com bloqueio temporário se o prompt não
    responder;
  - OSC 7 também atualiza `_currentDirectory`.
- Sempre que `_currentDirectory` muda, `notifyListeners()` dispara e o workspace
  sincroniza.

---

## 4. I/O e explorador de arquivos

### TD-13 — Leitura e escrita de arquivos local/remota (`file_content.dart`)
- Local: `dart:io`; shell remoto: `base64` via PTY; SSH direto:
  `TerminalController.readRemoteFileBytes`/`writeRemoteTextFile` usam SFTP
  (`SshSession.readFileBytes`/`writeFileBytes`), sem passar pelo PTY.
- No modo SSH direto, `listShellDirectory`, `statShellPath`, `shellPathExists`,
  `renameShellPath`, `chmodShellPath`, `deleteShellPath` e criação de
  pasta/arquivo/link também usam SFTP; `runShellCommand` usa canais `exec`
  independentes, e `_runInteractiveShellCommand` fica reservado a consultas de
  `pwd`/prompt no shell interativo.
- Local: `dart:io` (`File.readAsBytes`, `File.writeAsString`).
- Remoto: `base64 < 'caminho'` para leitura e
  `printf '%s' '<base64>' | base64 -d > 'caminho'` para escrita, com marcador
  `__TERMUP_WRITE_OK__` para confirmar.
- `readTextFile` decodifica com `allowMalformed: true`.
- `CodeViewerDrawer` não tem mais `_pathBar` nem barra inferior; o `CodeEditor`
  usa `readOnly: false` e é envolvido por `Listener` que detecta botão
  secundário (`kSecondaryMouseButton`) e abre `showGeneralDialog` com
  `transitionDuration: Duration.zero` (sem animação) exibindo
  `_CodeContextMenu` com **Copiar** (`controller.copy()`), **Colar**
  (`controller.paste()`) e **Salvar** (`_save` → `writeTextFile`, local via
  `File.writeAsString`, remoto via `writeRemoteTextFile`). Os itens usam
  `InkWell` com `mouseCursor: SystemMouseCursors.click`. Erros de gravação
  ficam em `_saveError` em uma faixa acima do editor sem substituir o conteúdo.
- `quoteShellPath` faz aspas simples POSIX com escape de `'`.
- Timeouts: leitura remota 20–30 s; escrita 30 s.

### TD-14 — Listagem remota e metadados
- Local: `Directory.list(followLinks: false)` + `FileStat` (tipo, mtime);
  diretórios primeiro, depois nome case-insensitive.
- Remoto: script POSIX em `TerminalController.listShellDirectory` via `for` com
  globs (`*`, `.[!.]*`, `..?*`), detecta diretório e obtém mtime com
  `stat -c %Y` (GNU) ou `stat -f %m` (BSD), usando prefixo `./` para nomes que
  começam com `-`.
- Formato de saída: `d:<epoch>:<nome>` (diretório) ou `f:<epoch>:<nome>`
  (arquivo); o parser fatia apenas no primeiro `:` após o epoch, então nomes com
  `:` funcionam.
- `ShellDirectoryEntry` carrega `name`, `isDirectory`, `modified` (opcional).
- `statShellPath` (GNU/BSD) usado em propriedades/detalhes.
- Operações remotas: `shellPathExists`, `renameShellPath`, `chmod`, `rmdir`,
  `rm`, criar com `mkdir`/`touch`/`ln -s` — sempre entre aspas POSIX.

### TD-15 — Layout do explorador
- Grid padrão: célula 252 × 40 px, cálculo de colunas por largura disponível,
  espaçamento 8 px.
- Lista: `ListView.builder`; cabeçalho fixo “Nome” / “Modificado”; linha com
  ícone (coluna 24 px), nome flexível e data à direita (coluna 176 px);
  `minHeight` 44 px.
- Preferências de exibição (`showHidden` e `layout`): alteradas por um grupo
  inline de três `_FilesGroupedActionButton` (ocultos, lista, grade) na barra
  de ações; `selected` (usado em lista/grade) altera apenas a cor do ícone para
  `accent`, sem fundo destacado; o botão de ocultos só alterna
  `visibility_rounded`/`visibility_off_rounded` sem `selected`. Cada toque
  atualiza o estado local e persiste via `onFilesSettingsChanged` (sem modal).
- Sidebar 260 px.
- Modal de detalhes: tabela de metadados com coluna fixa de 140 px.
- `files/drawer` usa `_FileTile` / `_FileListRow`; ícones de imagem usam
  `Icons.image_outlined`; ações são decididas em `_entryTap` e
  `_entryDoubleTap`.

### TD-16 — Visualizador de imagens com carregamento preguiçoso
- Lista vertical: `ListView.builder` sem `itemExtent` fixo e `cacheExtent: 0`,
  dentro de um `SingleChildScrollView` horizontal único quando alguma imagem é
  mais larga que o drawer (`contentWidth = max(largura do drawer, maior
  largura de imagem)`); cada item tem altura `_imageHeightFor(index, width,
  height)` (altura do drawer × zoom ou largura × zoom / proporção) e recebe
  `referenceWidth`/`referenceHeight` do corpo, exibindo a imagem inteira
  empilhada sem rolagem interna; `_listItemHeightFor` soma `2 * Space.gap` e o
  item aplica `Padding(all: Space.gap)`; a largura de conteúdo horizontal é
  `max(largura do drawer, maiorLarguraDeImagem + 2 * Space.gap)`, criando
  margem entre imagens nos dois eixos. O post-frame do salto inicial da lista
  chama `_updateWindow()` para carregar as imagens visíveis após trocar de
  modo. `_ImageStage` aplica `Padding(all: Space.gap)` ao redor da imagem também
  no modo único (o overflow considera `imageWidth/Height + 2 * Space.gap`), e
  `_stage` agenda `_ensureLoaded` em post-frame quando um item visível está sem
  provedor e sem erro, evitando spinner infinito.
- `_updateWindow` mantém até 24 provedores em cache (remove apenas os mais
  distantes fora da janela) e `_windowFor` inclui `center ± 2` além dos itens que
  intersectam a viewport com buffer, evitando recarregamento/piscar durante a
  rolagem.
- `_aspectRatios` é persistente (não é removido ao reciclar provedores); ao
  carregar uma proporção de item acima do atual, o offset do scroll é ajustado
  para compensar a mudança de altura. `_windowFor` inclui todos os itens
  visíveis na viewport com uma viewport de buffer (não apenas ±1), evitando
  spinners presos em imagens pequenas; `_ensureLoaded` não descarta o provedor
  se o índice sair da janela durante o carregamento.
- Índice atual derivado da **primeira imagem visível no topo** do scroll,
  somando as alturas variáveis dos itens (`_listOffsetForIndex` para alinhar a
  imagem atual no topo no salto inicial). Ao alterar zoom ou base no modo lista,
  `_openDisplaySettings` aplica a nova configuração com `_currentIndex = 0` e
  troca para `_ImageMode.single`; `_resetListFromFirstImage` aguarda
  `_ensureLoaded(0)` (que compartilha a `Future` de carregamento em andamento),
  espera o frame do modo único e só então volta para `_ImageMode.list` com
  `_listReady = false`, remontando a lista do zero (scroll vertical/horizontal em
  0). Um `_listResetToken` invalida o reset assíncrono se o usuário trocar de
  modo, alterar novamente a configuração ou fechar o drawer durante o
  carregamento; `_ensureLoaded` retorna a `Future` pendente para quem aguarda o
  índice 0, e o provedor do índice 0 nunca é descartado pelo cache.
- Janela de carregamento: `{centro - 1, centro, centro + 1}`; ao mudar, provedores
  fora da janela são removidos e têm `evict()` chamado no `ImageCache`.
- Cada imagem é carregada via `readBinaryFile` e armazenada como
  `ResizeImage.resizeIfNeeded(2048, null, MemoryImage(bytes))` (limite de 2048 px
  de largura).
- `dispose` faz `evict()` de todos os provedores restantes.
- Extensões de imagem reconhecidas: `.png`, `.jpg`, `.jpeg`, `.gif`, `.webp`,
  `.bmp` (SVG não é imagem aqui; abre no visualizador de código/XML).
- Modo único usa o mesmo mapa de provedores com janela `{centro}`.
- Erros: mostra “Não foi possível carregar a imagem.”; bytes vazios também são
  tratados como erro.
- Sem barra de caminho e sem legenda sob a imagem: nome e `n / total` ficam no
  `_titleBar`. O botão `tune_rounded` (`Configuração de exibição`) abre
  `_ImageDisplaySettingsDialog` (modal 560 px) com slider `_zoomPercent`
  (10–400, passos de 5, padrão 100) e rádios `_ImageZoomBase.height` (padrão)
  e `_ImageZoomBase.width`.
- `_readAspectRatio` usa `ui.ImmutableBuffer`/`ui.ImageDescriptor` para obter a
  proporção da imagem ao carregar os bytes (armazenada em `_aspectRatios`).
- `_ImageStage` recebe `zoomPercent`/`zoomBase` e usa `LayoutBuilder` com as
  dimensões do corpo do drawer (`viewportWidth`/`viewportHeight`, sem padding
  externo). Na base altura: `imageHeight = viewportHeight * zoom`; na base
  largura: `imageWidth = viewportWidth * zoom`; a outra dimensão é derivada da
  proporção real da imagem (sem clamp). O bloco tem exatamente
  `imageWidth × imageHeight`, com a imagem `BoxFit.fill` e borda em
  `DecorationPosition.foreground` (sem padding/recorte). Se couber, centraliza;
  se exceder, `_ImageStage` (stateful, `_verticalScroll`/`_horizontalScroll`)
  usa `SingleChildScrollView` aninhados com `Scrollbar` visível para rolar a
  imagem+bloco.

- O cálculo do zoom usa o tamanho total do container: na base altura
  `contentHeight = altura do drawer × zoom`; na base largura
  `contentWidth = largura do drawer × zoom`. O total inclui a margem de 8 px da
  imagem nos quatro lados e o padding do container (8 px nos quatro lados no
  modo único; 8 px só à esquerda/direita no modo lista): `horizontalExtra = 32`
  e `verticalExtra = 32` (único) ou `16` (lista).
### TD-17 — Outros visualizadores
- Markdown: `MarkdownBody` com estilo próprio; `imageDirectory` apenas local;
  links externos via `xdg-open`/`open`/`cmd`.
- Código: `re_editor` com `CodeLineEditingController` editável; mapa de
  linguagens por extensão/nome; `atom-one-dark` ou `atom-one-light` conforme
  `Theme.of(context).brightness`.
- Todos usam `Focus(autofocus)` e `Esc` para fechar a rota.

---

## 5. Tema e ícones

### TD-18 — Visualizador de vídeo com `mpv_kit_video`
- Dependências: `mpv_kit: ^0.1.2` e `mpv_kit_video: 0.1.6` (fixado). O
  `mpv_kit_video` reexporta o `mpv_kit` e depende de `mpv_kit_libs` (hook de
  build que baixa/empacota libmpv e suas dependências como code assets).
  - **Não usar 0.1.8/0.1.9:** o `anime4k.dart` publicado referencia tipos
    (`Anime4kMode`, `Anime4kVariant`, `Anime4kGateDecision`) ausentes no
    pacote, quebrando a compilação de testes.
  - **`dependency_overrides: meta: ^1.19.0`:** `mpv_kit_libs` → `hooks` →
    `record_use` exige `meta ^1.19.0`, enquanto o Flutter 3.41.9 fixa
    `meta 1.17.0`. O override resolve o grafo; analyze/test/build passam.
- Linux: o hook coloca `libmpv.so.2` e dependências em `bundle/lib`
  (`RUNPATH $ORIGIN`). O plugin nativo `mpv_kit_video` é compilado em CMake
  (requer `libepoxy`/GTK presentes no toolchain do Flutter) com backend
  Vulkan, OpenGL e fallback software.
- Em runtime no Linux, `VideoDrawer` passa explicitamente
  `Player(libraryPath: p.join(dirname(Platform.resolvedExecutable), 'lib',
  'libmpv.so.2'))` quando o arquivo empacotado existe; nos demais casos usa o
  resolvedor padrão do `mpv_kit`.
- **Locale:** libmpv exige `LC_NUMERIC == "C"`; caso contrário `mpv_create`
  retorna `NULL`. GTK/Flutter aplicam o locale do sistema (ex.: `pt_BR.UTF-8`,
  vírgula decimal), então `lib/native_locale.dart` (`ensureMpvLocale()`) chama
  `setlocale(LC_NUMERIC, "C")` via FFI no início de `main()` e antes de criar o
  `Player` no `VideoDrawer`. Sem isso, qualquer sistema com locale não-C falha
  com “Não foi possível iniciar o reprodutor de vídeo”.
- `VideoDrawer` (`lib/video_drawer.dart`) é uma rota **full width** aberta por
  `showGeneralDialog` com slide da direita (mesmo padrão dos visualizadores).
  Ciclo de vida: `Player()` → `MpvVideoController.create(player)` →
  `player.open(Uri.file(path).toString())`; `dispose` cancela a assinatura de
  erros e chama `player.dispose()` (que dispara o dispose hook do controller).
- Controles reativos via `MpvState` (`paused`, `position`, `duration`,
  `muted`, `volume`, `buffering`, `completed`) com `StreamBuilder`; seek usa
  estado local de arraste (`_dragPositionMs`). Ao finalizar, play faz seek para
  zero e reproduz.
- Reprodução remota (SSH) não é suportada: o mpv roda localmente e o arquivo
  remoto não é baixado; a UI mostra mensagem centralizada.
- Extensões em `videoExtensions`/`isVideoFile`; `.ts`/`.mts` ficam de fora para
  não conflitar com TypeScript. Ícone `movie_outlined` no explorador.
- Testes: `test/video_drawer_test.dart` cobre detecção de extensões e render
  full width com a mensagem de limitação remota (sem inicializar libmpv).
- O Player mpv é envolvido por `GestureDetector` sobre o `MpvVideo`: clique
  em qualquer ponto do vídeo chama `_togglePlayback` (`playOrPause`, ou
  `seek(Duration.zero)` + `play()` quando `completed`). O botão de repetição
  usa `player.loopFile.stream` e `player.setLoopFile(!looping)`
  (`loop-file` no mpv), com ícone `repeat_one_on_rounded` e cor de destaque
  quando ativo.

### TD-19 — Tema de interface como `ThemeExtension`
- `InterfaceColors extends ThemeExtension<InterfaceColors>` em
  `lib/interface_theme.dart`; 12 cores.
- `InterfaceThemeCatalog.load()` lê `assets/themes/termup-dark.json` e
  `assets/themes/termup-light.json`, com fallback constante em caso de erro.
- `brightness` derivado de `colors.bg.computeLuminance() > 0.5`.
- Derivados:
  - `selection`: escuro → `lerp(bg, preto, 0.35)`; claro → `lerp(bg, branco, 0.65)`;
  - `scrim`: fundo claro → `0x73000000` (véu escuro); fundo escuro →
    `0x59FFFFFF` (véu claro).
- Instanciado em `ThemeData` com `ColorScheme.fromSeed`, `surface: colors.bg`,
  `TooltipThemeData` usando `colors.hover`/`line`/`text`.
- Temas de terminal (`lib/terminal_themes.dart`) são separados da interface.
- Cores de status do Git adaptam verde/roxo/amarelo no tema claro para contraste.

### TD-20 — SVG e ícones
- `flutter_svg` com assets em `assets/icons/`.
- `git-scm.svg`: cópia limpa (sem `DOCTYPE`/comentário), mantendo `#F05133`.
- `docker.svg`: copiado do arquivo original (azul `#2497ED`).
- Em botões/ícones desabilitados, aplica-se `ColorFilter.mode(color, BlendMode.srcIn)`
  para tingir com `muted`; habilitados mantêm a cor de marca.
- `SvgIcon` (`lib/svg_icon.dart`) encapsula `SvgPicture.asset` em um
  `SizedBox` quadrado sem passar `width`/`height` ao `SvgPicture`: o backend
  `vector_graphics` recalcula a largura pela altura usando a proporção
  intrínseca do SVG, então um asset não quadrado (como `docker.svg`,
  400 × 286,77) ficaria mais largo que 24 px e deslocaria texto/botões. Com o
  `SizedBox` externo e `BoxFit.contain`, o layout permanece quadrado e a arte
  é centralizada preservando a proporção.
- `_FilesGroupedActionButton` aceita `IconData? icon` ou builder
  `iconBuilder(Color)` para permitir SVG; todos os ícones SVG (menu do
  terminal, explorador, cabeçalhos GitGUI/Docker) usam `SvgIcon`.

---

## 6. Mini apps

### TD-21 — GitGUI
- `lib/git_drawer.dart` (`GitDrawer`) aceita `controller`, `visible`,
  `onClose` e `path` opcional (quando informado, usa esse diretório em vez de
  `controller.currentDirectory`). O título usa `onClose` no botão **Fechar**
  (o antigo botão Atualizar foi removido).
- Detecta sessão remota e usa `Process.run('git', ['-C', dir, ...])` no local ou
  `runShellCommand` no remoto (com marcador de saída).
- Consulta branches (`branch --sort=refname --format=...`), status
  (`status --porcelain=v1 --untracked-files=all`), remotes (`remote -v`);
  preserva ordem estável das mudanças em stage (`_changeOrder`); abas
  Branches/Stage/Remotos; detalhes da branch em drawer de rota (1080 px);
  push/pull com seleção de remote e argumentos.
- Aba Branches: barra inferior com `_GitDialogButton('BAIXAR')` abrindo
  `_DownloadBranchDialog` (560 px: remoto em lista radio `_GitRemoteRow`,
  nome da branch, `_GitCheckboxRow` para **Recriar branch** e
  **Executar checkout**). `_downloadBranch` executa fetch explícito
  `git fetch <remoto> +refs/heads/<branch>:refs/remotes/<remoto>/<branch>`,
  valida `rev-parse --verify --quiet` da ref remota, verifica se a local existe
  (`show-ref --verify --quiet`), pede confirmação
  (`_ConfirmRecreateBranchDialog`), apaga com `git branch -D`, cria tracking com
  `git branch --track <branch> refs/remotes/<remoto>/<branch>` e opcionalmente
  faz `git checkout <branch>`. Se a branch recriada for a atual, guarda o commit
  antigo, faz `git checkout --detach <ref-remota>`, apaga/recria a branch e
  sempre faz checkout de volta nela; em falha de criação tenta restaurar a
  branch antiga. A aba selecionada é mantida por um `TabController` próprio no
  estado do `GitDrawer`.
- Nova branch: `_NewBranchDialog` chama `onCreate(name, checkout)`;
  `_createBranch` usa `git branch <nome> <base>` ou
  `git checkout -b <nome> <base>` conforme o checkbox **Executar checkout**.
- Exclusão de branch: `_ConfirmDeleteBranchDialog` (stateful) retorna `null`
  (cancelar) ou o valor do checkbox **Forçar exclusão**; `_deleteBranch` usa
  `git branch -d` por padrão e `git branch -D` quando `force` é verdadeiro.
- Aba Remotos: `_parseRemoteEntries` agrupa linhas `nome URL (fetch|push)` em
  `_GitRemote` (`name`, `fetchUrl`, `pushUrl`); `_remotes` mantém os nomes para
  os diálogos de push/pull. A tabela tem cabeçalho Nome/URL e linhas clicáveis
  com colunas alinhadas (ícone 24 px, nome 140 px, URL flexível; ellipsis por
  coluna). `_RemoteDialog` (560 px) salva via `_saveRemote`
  (`git remote add`, `rename`, `set-url`, `config remote.<nome>.pushurl` e
  `--unset-all`) e exclui via `_deleteRemote` (`git remote remove`) com
  confirmação; `_load()` é chamado após mudanças.
- No app atual abre como overlay sobre o workspace (720 px), não como drawer
  global; o overlay Docker Compose também usa 720 px.

### TD-22 — Docker Compose: descoberta e estado
- Descoberta local com `Directory.list` e remota com `listShellDirectory`;
  candidatos: extensão `.yml`/`.yaml` cujo nome contenha “compose”; ordenação
  por prioridade (`compose.yaml`, `compose.yml`, `docker-compose.yaml`,
  `docker-compose.yml`, depois alfabética).
- Parsing com `package:yaml` (`loadYaml`); serviços em `services` (nome,
  `image`).
- Estado dos serviços via `docker compose ps --all --format
  '{{.Service}}\t{{.State}}\t{{.Status}}'`; parser divide por tab, agrega por
  serviço usando rank (`running` > `restarting` > `paused` > `created` >
  desconhecido > `dead`).
- `DockerDrawer` aceita `statusLoader` injetável
  (`Future<Map<String, DockerServiceState>> Function(String composePath)`),
  usado em testes para evitar executar Docker real.
- `_composeCommand` local usa `Process.run('docker', ['compose', '-f', ...])`
  com timeout padrão de 120 s; a consulta `ps` usa `timeout: null` para não
  deixar `Timer` pendente em testes com `fake_async`. Remoto usa shell com
  `2>&1` e marcador `__TERMUP_DOCKER_EXIT__<código>`.
- Ação de execução/parada/derrube bloqueia enquanto `_busy` e atualiza o estado
  ao final.

### TD-23 — Docker Compose: edição de serviço
- Clicar no serviço abre `_ServiceEditDrawer` via `showGeneralDialog` com slide
  da direita; largura máxima 720 px.
- Campos e transformação:
  - `image`, `container_name`, `command`, `restart`: escalares;
  - `ports`, `volumes`: listas de strings (uma por linha, linhas vazias
    ignoradas);
  - `environment`: mapa `KEY: VALUE` (aceita lista `KEY=VALUE` na leitura);
    valida `KEY=VALOR` na gravação.
- Só campos alterados entram no `Map<String, Object?> updates`; campos
  esvaziados viram `null` e são removidos via `YamlEditor.remove` somente se
  existiam no mapa original.
- Gravação com `YamlEditor(_content)`: `update`/`remove` por caminho
  `['services', nome, campo]`, preservando comentários e o restante do arquivo;
  salva via `writeTextFile`; em seguida re-parseia, preserva seleção existente e
  atualiza estados.
- O drawer usa `_DockerTextButton` (altura mínima 48 px) e `_DockerIconButton`
  (padding 8 px, ícone 24 px). Os checkboxes (geral e por serviço) usam
  `mouseCursor: SystemMouseCursors.click`; a linha do serviço não tem mais
  botão play individual (execução só pela barra inferior).

### TD-24 — Automações e integração remota
- `ScriptStore` persiste `scripts.json` atomicamente; `ScriptEntry`
  (`id`, `name`, `path`, `context`, `RunContext`, `environment`). O mapa
  `environment` é salvo em `environment` no JSON; entradas antigas sem o campo
  carregam vazio e nomes inválidos (`isValidEnvName`) são ignorados ao ler.
- `buildScriptCommand` gera comando POSIX (`VAR='valor' ...`) ou PowerShell
  (`$env:VAR = 'valor'; ...`) conforme o contexto, com escape de aspas simples;
  o mesmo prefixo POSIX é enviado por `runScriptRemote` no comando remoto.
- Em SSH, `runScriptRemote` lê o script local, envia em base64, grava em
  `/tmp`, executa no diretório remoto e remove.
- Sessões SSH diretas usam SFTP/exec quando disponíveis. Se o servidor recusar
  SFTP (`open failed`) ou exec (`Apenas acesso SSH interativo é permitido`),
  `TerminalController` faz fallback tipando os comandos silenciosos no shell
  interativo aberto: listagem/stat/exists/rename/chmod/delete/create e
  leitura/escrita de arquivo via base64 continuam funcionando; o diretório
  atual é atualizado via `pwd -P` no prompt. `runShellCommand` tenta exec e, se
  retornar erro ou for recusado, usa o mesmo fallback interativo.

- `ScriptDrawer` exige `onClose`; a barra de título tem `_HeaderIconButton` de
  fechar e a barra inferior tem `_DialogButton('ADICIONAR')` chamando `_create`.
- O formulário `_ScriptFormDialog` tem no input **Caminho** um suffixIcon de
  pasta (`_HeaderIconButton`, tooltip **Selecionar script**) que chama
  `file_selector.openFile` e preenche `_path`.
- O formulário `_ScriptFormDialog` tem `_EnvPair` (dois `TextEditingController`)
  para o catálogo de variáveis; mantém sempre um par vazio final,
  `_onEnvChanged` anexa um novo par vazio quando o último é preenchido e remove
  pares intermediários totalmente vazios; valida nome
  (`^[A-Za-z_][A-Za-z0-9_]*$`) e duplicidade antes de salvar.
- Migração única de `~/.config/flutter_term` descrita em
  `README.md`/`script_store.dart`.

---

## 7. Área de transferência de arquivos

### TD-28 — Arquitetura da área de transferência
- `ClipboardStore` (`lib/clipboard_store.dart`) é um `ChangeNotifier` global
  (instância única em `TerminalPage`, passada ao `FilesDrawer`), mantido em
  memória com `maxItems = 20`. Cada `ClipboardItem` tem `name`, `path`,
  `isDirectory`, `operation` (`copy`/`move`), `remote` e opcionalmente
  `sshSession` (sessão direta de origem para permitir remoto→local a partir de
  uma aba local). `add` deduplica por `(path, remote, sshSession)`, atualiza a
  operação e insere no topo; `remove`/`clear` notificam apenas quando a lista
  muda.
- `file_transfer.dart`:
  - local: cópia recursiva com `dart:io` (preserva symlinks); `move` tenta
    `rename` e cai para copiar+apagar em cross-device (EXDEV); `overwrite`
    valida a origem antes de apagar o destino;
  - remoto: `cp -a --`, `mv --` e `rm -rf --` com `quoteShellPath` e marcador
    `__TERMUP_TRANSFER_OK__` via `runShellCommand`; origem validada com
    `shellPathExists`;
  - nomes livres: `uniqueLocalDestination`/`uniqueRemoteDestination` geram
    `nome (1)`, `nome (2)`, ... (pastas não têm extensão quebrada).
- `ClipboardDrawer` (`lib/clipboard_drawer.dart`) é uma rota
  `showGeneralDialog` deslizando da direita, com `Align(centerRight)` e
  `maxWidth: 720`. Recebe `controller`, `directory`, `remote`, `store` e
  `onChanged`. A lista reage via `ListenableBuilder(store)`; cada operação usa
  `_busyItem` (spinner na linha) e o rodapé `_feedbackView` fica restrito a
  erros/validações (sem status de sucesso); `onChanged` dispara `_load()` no
  `FilesDrawer` para atualizar a listagem atrás do drawer. Adicionar item via
  `_addToClipboard` não mostra `SnackBar`.
- Conflito: `_ConflictDialog` devolve `keepBoth`/`overwrite`/cancelar.
  `samePath` + cópia vai direto para nome único; `samePath` + mover é no-op
  com aviso; pasta dentro de si é bloqueada por caminho normalizado
  (`posix` no remoto, plataforma no local).
- Menu de contexto do arquivo (`_FileContextMenu` em `files_drawer.dart`):
  aberto por `InkWell.onSecondaryTapUp` em `_FileTile` e `_FileListRow`,
  posicionado nas coordenadas globais, com `Esc` para cancelar.
- `_paste` compara `item.remote` com o `remote` do destino: mesmo contexto usa
  os caminhos local/local e remoto/remoto existentes; contexto diferente usa
  `copyLocalToRemotePath`/`moveLocalToRemotePath` (sessão direta do destino) ou
  `copyRemoteToLocalPath`/`moveRemoteToLocalPath` (sessão direta guardada no
  item). Sem sessão direta (SSH via shell) ou com sessão encerrada, mostra erro.
- Transferências cross-context usam `SshSession.uploadFile`/`downloadFile`
  (streaming SFTP), `createLink`/`readLink` para symlinks e recursão para
  pastas (`SftpFile.write`/`downloadTo`); no move a origem só é apagada depois
  da cópia completa.
- Testes: `clipboard_store_test.dart`, `file_transfer_test.dart` e
  `clipboard_drawer_test.dart`; `files_drawer_test.dart` verifica o botão Colar
  abrindo o drawer.

### TD-29 — Perfis de conexões SSH
- `SshConnectionStore` (`lib/ssh_connection_store.dart`) é um
  `ChangeNotifier` com persistência própria em
  `~/.config/termup/ssh_connections.json` (`{"version": 1, "connections": [...]}`).
  Cada `SshConnection` tem `id`, `name`, `host`, `port` (padrão 22), `user` e
  `identityFile`; não há campo de senha. `fromJson` ignora entradas inválidas
  (id/nome/host vazios ou porta fora de 1–65535). `create`/`update`/`delete`
  ordenam por nome/host/porta e só trocam o estado em memória depois que a
  escrita atômica (`.tmp` + `rename`) tem sucesso; `load` guarda o erro de
  leitura em `error` sem quebrar o drawer.
- `SshConnectionsDrawer` (`lib/ssh_connections_drawer.dart`) é aberto por
  `FilesDrawer._openSshConnections` via `showGeneralDialog` (slide da direita,
  `maxWidth: 720`, `Esc`/scrim fecham). O cabeçalho tem `lan_rounded` e botão
  fechar; a barra inferior tem `_SshDialogButton('ADICIONAR')` chamando
  `_create`. A lista reage ao store, clicar na linha chama
  `connectSshWithDialogs`, o lápis abre `_SshConnectionFormDialog`
  (`maxWidth: 720`, validação em pt-BR, `ADICIONAR`/`SALVAR` e `EXCLUIR` com
  `_DeleteSshConnectionDialog`). O campo de chave aceita PEM/OpenSSH e tem
  `_SshIconButton` de pasta como `suffixIcon` do `TextField` (tooltip
  **Selecionar chave**, `file_selector.openFile`, `hoverEffect: false`). Durante a conexão a linha
  mostra spinner e erro vai para banner; `onConnected` recebe
  `(connection, session, directory)`.
  `FilesDrawer` aceita `sshConnections:` e `onSshConnected` opcionais; o botão
  fica no grupo de ferramentas com tooltip **Conexões SSH**.
- Testes: `ssh_connection_store_test.dart` (persistência/CRUD/entradas
  inválidas), `ssh_connections_drawer_test.dart` (adicionar, editar, excluir,
  validação e falha de conexão) e `files_drawer_test.dart` (botão
  abrindo/fechando o drawer).

### TD-30 — Sessão SSH direta (`ssh_session.dart`) e integração
- `SshSession` encapsula `SSHClient` + `SftpClient` do `dartssh2`:
  - `connect()`: `SSHSocket.connect` com timeout de 15 s; carrega chave
    configurada ou chaves padrão (`id_ed25519`/`id_ecdsa`/`id_rsa`), extrai
    blocos PEM/OpenSSH via `pem_key_parser.dart` e decodifica chave
    criptografada em `Isolate.run` com até 3 prompts de passphrase;
    `SSHClient` com `handshakeTimeout` 15 s, `authTimeout` 30 s,
    `keepAliveInterval` 30 s, `maxPasswordAttempts`/
    `maxKeyboardInteractiveAttempts` 3; erros viram `SshConnectionException`
    com mensagem pt-BR.
  - `pem_key_parser.dart`: extrai blocos `*PRIVATE KEY*`, detecta criptografia e
    converte para `SSHKeyPair`s do `dartssh2`: OpenSSH direto; PKCS#1/SEC1
    legado (com decrypt `EVP_BytesToKey` MD5 + AES-CBC/3DES); PKCS#8
    `PRIVATE KEY` (RSA, EC via curva + derivação de ponto PointyCastle,
    Ed25519 via `pinenacl`); `ENCRYPTED PRIVATE KEY` PBES2/PBKDF2
    (HMAC-SHA1/224/256/384/512 + AES-128/192/256-CBC ou 3DES-CBC, PKCS#7).
    Senha errada vira `SSHKeyDecryptError` e alimenta o retry de passphrase.
  - Host key: `SSHKnownHosts` lê/verifica `~/.ssh/known_hosts` via
    `onVerifyHostKeyBlob`; `hostKeyAlgorithms` prioriza o tipo de chave já
    registrado para o host; desconhecido pergunta fingerprint e acrescenta
    `SSHKnownHosts.line`; alterado/revogado bloqueia; falha ao gravar aborta.
  - Shell/exec: `openShell(rows, columns)` abre canal com PTY
    `xterm-256color`; `runCommand` usa `runWithResult` (stdout/stderr/exitCode)
    com timeout; `resolveHomeDirectory` tenta `printf %s "$HOME"` e cai para
    `sftp.absolute('.')`.
  - SFTP: listar, `stat`, `exists`, ler/escrever bytes, criar pasta/arquivo,
    link via exec `ln -s`, renomear, remover, `rmdir`, `chmod` via `setStat`,
    além de `uploadFile`/`downloadFile` em streaming, `readLink`,
    `remoteType` e `deleteRecursive` para transferências local↔remoto.
    `close()` fecha SFTP e cliente.
- `TerminalController` aceita `sshSession:`; `attachSshSession` reusa o mesmo
  controller na reconexão. O shell SSH alimenta `_handlePtyOutput` e o resize
  chama `resizeTerminal`; `restart` reabre o canal. `runShellCommand` usa exec
  no modo direto e o mecanismo de marcadores no shell remoto/local; `pwd` e
  sincronização de prompt continuam usando `_runInteractiveShellCommand`.
- `connectSshWithDialogs` (em `ssh_connections_drawer.dart`) implementa
  `SshInteraction` com modais: confirmação de host key (560 px), senha/
  passphrase (480 px) e `keyboard-interactive`/2FA (480 px). A mesma função é
  usada no drawer e na reconexão da aba.
- `TerminalPage` (`main.dart`): `_openSshWorkspace` cria a aba SSH com título
  `Conexão — diretório`; `SshConnectionStore` é compartilhado entre drawer e
  página. `_watchSshSession` detecta queda e mostra `_DisconnectedSshView` com
  botão **RECONECTAR**; `_reconnectSshTab` busca o perfil atualizado no store e
  chama `connectSshWithDialogs`. `dispose`/fechamento de aba fecham a sessão.
  `workspaces.json` persiste `sshConnectionId`/`sshConnectionName`; restauração
  cria workspace SSH desconectado sem iniciar shell local.
- Fluxo remoto compartilhado: `FilesDrawer`/visualizadores/Git/Docker já usam
  `isRemoteShell()` + `runShellCommand`/`readBinaryFile`; no SSH direto esses
  caminhos passam por SFTP/exec do `SshSession` sem reescrever cada drawer.
  Transferências local↔remoto usam as funções de `file_transfer.dart` sobre
  SFTP; vídeo remoto continua bloqueado.

## 8. Qualidade, testes e acessibilidade

### TD-25 — Estratégia de testes
- `flutter_test`; 67 testes passando + 2 opt-in (`pty_smoke_test.dart` e
  `ssh_smoke_test.dart`); `flutter analyze` sem avisos.
- `pem_key_parser_test.dart` gera chaves RSA/EC/Ed25519 via `openssl` (teste é
  pulado se o binário não estiver disponível) e cobre PKCS#8, PEM legado,
  versões criptografadas e senha errada.
- Seams de injeção usados:
  - `SettingsStore(filePath:)`, `FavoritesStore(filePath:)`,
    `WorkspaceStore(filePath:)`, `SshConnectionStore(filePath:)`;
  - `DockerDrawer(statusLoader:)` para não rodar Docker em testes;
  - `FILES`/`TERMUP_FORCE_SHELL_FILES` para simular shell remoto em testes do
    controller;
  - `ssh_smoke_test.dart` opt-in via `TERMUP_SSH_E2E=1` e variáveis
    `TERMUP_SSH_HOST/PORT/USER/KEY` contra um sshd real (inclui copiar/mover
    local↔remoto).
- Testes de widget que fazem I/O usam loops com `tester.runAsync(() async =>
  Future.delayed(...))` + `tester.pump()` para deixar operações assíncronas
  concluírem.
- **Cuidado com `Process.run` em testes de widget:** iniciar processos reais
  dentro da zona `fake_async` deixa timers pendentes; por isso o status do
  Docker é injetável e `ps` não usa `Future.timeout`.
- `pty_smoke_test.dart` e `ssh_smoke_test.dart` são opt-in (integrações reais
  de pty e sshd); não rodam por padrão.
- Testes cobrem stores, temas, CLI, drawers, visualizadores (incluindo
  extensões de vídeo e limitação remota), Docker (drawer, serviços, edição e
  estado vazio), área de transferência (store, transferências locais e drawer),
  conexões SSH (store, drawer, parser PEM, transferências cross-context,
  metadados de workspace e smoke real opt-in com exec/SFTP/shell/transferências)
  e workspace.

### TD-26 — Acessibilidade e UX técnica
- Separador do breadcrumb `›` dentro de `ExcludeSemantics` (decorativo).
- Ícones de ação usam `semanticLabel`/`Tooltip`; tooltips com
  `waitDuration` de 400–500 ms.
- Áreas de clique: abas e botões de barra com 40–48 px; botões de diálogo com
  48 px.
- `Focus`/`FocusNode` explícitos para terminal, explorador, drawers e overlays;
  `ExcludeFocus`/`IgnorePointer` para superfícies fechadas ou cobertas.
- `CallbackShortcuts` globais:
  - `Ctrl+Shift+E` (ou `Cmd+Shift+E` no macOS): drawer de Automações;
  - `Ctrl+Shift+R` / `Cmd+Shift+R`: reinicia o shell ativo no diretório do
    workspace;
  - `Esc`: fecha overlay/drawer ativo; no explorador sem mini app, volta ao
    terminal.
- `Esc` também é tratado em `_handleTerminalKey` quando o terminal tem foco e há
  mini app aberto.

### TD-27 — Convenções de código
- Interface e mensagens em pt-BR; nomes de classes/arquivos em inglês.
- Drawers/modais privados ficam no mesmo arquivo da feature (`_Files*`,
  `_Docker*`, `_ServiceEditDrawer`, etc.).
- Evitar dependências novas sem necessidade; `flutter_svg`, `yaml` e `yaml_edit`
  foram adicionadas por necessidades específicas (ícones SVG, parsing/edição de
  Compose).
- `unawaited(...)` explícito para operações fire-and-forget; tratamento de
  erros silencioso em persistência best-effort.
- Comentários e documentação de decisões: estes arquivos em `docs/` mais o
  `README.md`.

---

## 9. Decisões técnicas revertidas / armadilhas conhecidas

- **Grouped buttons no breadcrumb:** implementado e revertido; não reaplicar sem
  pedido.
- **`Navigator.pop` em overlay de Stack:** já causou bug (fechava a rota raiz).
  Overlays em Stack devem usar callback `onClose`.
- **`Future.timeout` em `Process.run` de teste:** deixa `Timer` pendente no
  `fake_async`; usar injeção ou evitar processo real em teste de widget.
- **Persistência de caminhos remotos:** `workspaces.json` guarda o último
  diretório; ao reiniciar, só caminhos locais existentes são restaurados (SSH
  não é reconectado automaticamente).
- **`changeDirectory` envia `cd` ao shell:** se houver um programa interativo em
  primeiro plano na aba, o `cd` vai para a entrada desse programa; é uma
  consequência aceita do modelo conectado.
- **Ícones de marca em SVG:** não usar `colorFilter` quando habilitados, para
  preservar as cores oficiais; aplicar `srcIn` apenas em estado desabilitado.
