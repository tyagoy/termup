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
| `xterm3` | Emulação VT100/ANSI e `TerminalView`. |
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
- Overlays **dentro da Stack** do workspace (não são rotas): GitGUI, Docker
  Compose, drawer de Automações e drawer de Opções.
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
- `WorkspaceTabState` (`directory`, `view`), `WorkspaceSnapshot` (`tabs`,
  `active`); `fromJson` ignora abas inválidas (diretório vazio), desconhecido
  vira `terminal` e `active` é limitado ao intervalo válido.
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
  `xterm.Terminal` + `Pty` (`flutter_pty`).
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
- Remoto: detectado por processos filhos do shell (`ssh`, `autossh`, `mosh`,
  `telnet`) via `/proc/<pid>/task/<pid>/children`, com cache de 2 s; variável
  `TERMUP_FORCE_SHELL_FILES=1` força modo remoto (testes).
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
- Local: `dart:io` (`File.readAsBytes`, `File.writeAsString`).
- Remoto: `base64 < 'caminho'` para leitura e
  `printf '%s' '<base64>' | base64 -d > 'caminho'` para escrita, com marcador
  `__TERMUP_WRITE_OK__` para confirmar.
- `readTextFile` decodifica com `allowMalformed: true`.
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
- Sidebar 260 px.
- Modal de detalhes: tabela de metadados com coluna fixa de 140 px.
- `files/drawer` usa `_FileTile` / `_FileListRow`; ícones de imagem usam
  `Icons.image_outlined`; ações são decididas em `_entryTap` e
  `_entryDoubleTap`.

### TD-16 — Visualizador de imagens com carregamento preguiçoso
- Lista vertical: `ListView.builder` com `itemExtent` igual à altura do
  viewport e `cacheExtent: 0`.
- Índice central derivado de `offset / viewportDimension` no listener do scroll.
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

### TD-17 — Outros visualizadores
- Markdown: `MarkdownBody` com estilo próprio; `imageDirectory` apenas local;
  links externos via `xdg-open`/`open`/`cmd`.
- Código: `re_editor` com `CodeLineEditingController`, somente leitura; mapa de
  linguagens por extensão/nome; `atom-one-dark` ou `atom-one-light` conforme
  `Theme.of(context).brightness`.
- Ambos usam `Focus(autofocus)` e `Esc` para fechar a rota.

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
- `_FilesGroupedActionButton` aceita `IconData? icon` ou builder
  `iconBuilder(Color)` para permitir SVG.

---

## 6. Mini apps

### TD-21 — GitGUI
- `lib/git_drawer.dart` (`GitDrawer`) aceita `controller`, `visible` e `path`
  opcional (quando informado, usa esse diretório em vez de
  `controller.currentDirectory`).
- Detecta sessão remota e usa `Process.run('git', ['-C', dir, ...])` no local ou
  `runShellCommand` no remoto (com marcador de saída).
- Consulta branches (`branch --sort=refname --format=...`), status
  (`status --porcelain=v1 --untracked-files=all`), remotes; preserva ordem
  estável das mudanças em stage (`_changeOrder`); abas Branches/Stage; detalhes
  da branch em drawer de rota (1080 px); push/pull com seleção de remote e
  argumentos.
- No app atual abre como overlay sobre o workspace (720 px), não como drawer
  global.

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
  (padding 8 px, ícone 24 px).

### TD-24 — Automações e integração remota
- `ScriptStore` persiste `scripts.json` atomicamente; `ScriptEntry`
  (`id`, `name`, `path`, `context`, `RunContext`).
- `buildScriptCommand` gera comando POSIX ou PowerShell conforme o contexto.
- Em SSH, `runScriptRemote` lê o script local, envia em base64, grava em
  `/tmp`, executa no diretório remoto e remove.
- Migração única de `~/.config/flutter_term` descrita em
  `README.md`/`script_store.dart`.

---

## 7. Área de transferência de arquivos

### TD-28 — Arquitetura da área de transferência
- `ClipboardStore` (`lib/clipboard_store.dart`) é um `ChangeNotifier` global
  (instância única em `TerminalPage`, passada ao `FilesDrawer`), mantido em
  memória com `maxItems = 20`. Cada `ClipboardItem` tem `name`, `path`,
  `isDirectory`, `operation` (`copy`/`move`) e `remote`. `add` deduplica por
  `(path, remote)`, atualiza a operação e insere no topo; `remove`/`clear`
  notificam apenas quando a lista muda.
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
  `_busyItem` (spinner na linha) e feedback no rodapé; `onChanged` dispara
  `_load()` no `FilesDrawer` para atualizar a listagem atrás do drawer.
- Conflito: `_ConflictDialog` devolve `keepBoth`/`overwrite`/cancelar.
  `samePath` + cópia vai direto para nome único; `samePath` + mover é no-op
  com aviso; pasta dentro de si é bloqueada por caminho normalizado
  (`posix` no remoto, plataforma no local).
- Menu de contexto do arquivo (`_FileContextMenu` em `files_drawer.dart`):
  aberto por `InkWell.onSecondaryTapUp` em `_FileTile` e `_FileListRow`,
  posicionado nas coordenadas globais, com `Esc` para cancelar.
- Local ↔ SSH é bloqueado comparando `item.remote` com o `remote` do
  explorador; em SSH o `cp`/`mv` executa no host da sessão atual.
- Testes: `clipboard_store_test.dart`, `file_transfer_test.dart` e
  `clipboard_drawer_test.dart`; `files_drawer_test.dart` verifica o botão Colar
  abrindo o drawer.

## 8. Qualidade, testes e acessibilidade

### TD-25 — Estratégia de testes
- `flutter_test`; 58 testes ao final desta documentação; `flutter analyze` sem
  avisos.
- Seams de injeção usados:
  - `SettingsStore(filePath:)`, `FavoritesStore(filePath:)`,
    `WorkspaceStore(filePath:)`;
  - `DockerDrawer(statusLoader:)` para não rodar Docker em testes;
  - `FILES`/`TERMUP_FORCE_SHELL_FILES` para simular shell remoto em testes do
    controller.
- Testes de widget que fazem I/O usam loops com `tester.runAsync(() async =>
  Future.delayed(...))` + `tester.pump()` para deixar operações assíncronas
  concluírem.
- **Cuidado com `Process.run` em testes de widget:** iniciar processos reais
  dentro da zona `fake_async` deixa timers pendentes; por isso o status do
  Docker é injetável e `ps` não usa `Future.timeout`.
- `pty_smoke_test.dart` é opt-in (integração real de pty); não roda por padrão.
- Testes cobrem stores, temas, CLI, drawers, visualizadores (incluindo
  extensões de vídeo e limitação remota), Docker (drawer, serviços, edição e
  estado vazio), área de transferência (store, transferências locais e drawer)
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
