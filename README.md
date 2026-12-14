# Termup

Emulador de terminal minimalista para Flutter Desktop (Linux, Windows e macOS),
com abas de shells independentes, menu de contexto no terminal e drawers para
automações, arquivos, Git e Docker Compose.

- Emulação VT100/ANSI com [`xterm3`](https://pub.dev/packages/xterm3)
  (`TerminalView`).
- Shell real via [`flutter_pty`](https://pub.dev/packages/flutter_pty), com
  `onResize` ligado ao pty (o terminal acompanha o tamanho da janela).
- Catálogo de automações persistido em JSON, com criação, edição e exclusão.
- Workspace por aba com alternância exclusiva entre **Terminal** e
  **Explorador de arquivos**, ambos ligados ao mesmo diretório.
- Explorador com volumes, favoritos, breadcrumb, layouts de grade/lista e
  visualizadores de Markdown, código, imagens e vídeo.
- **GitGUI** para branches, stage, commit, push e pull.
- **Docker Compose** para listar, executar, parar e editar serviços.

## Documentação de decisões

As decisões de negócio e técnicas que definem o estado atual do projeto ficam
em [`docs/`](docs/README.md):

- [`docs/business-decisions.md`](docs/business-decisions.md) — regras de negócio, UX e produto.
- [`docs/technical-decisions.md`](docs/technical-decisions.md) — arquitetura, estado, persistência, bibliotecas e testes.

## Download

O build Linux mais recente fica em
[Releases](https://github.com/tyagoy/termup/releases). Extraia o `.tar.gz` e
execute `bundle/termup`.

## Ícone

O ícone do app está em `assets/icon/termup.png` (raster principal) e
`assets/icon/termup.svg` (versão vetorial). No Linux o runner aplica o ícone à
janela (X11) e o GNOME/Wayland associa a janela ao `.desktop` de mesmo app ID;
no Windows o `.ico` está em `windows/runner/resources/app_icon.ico`; no macOS os
tamanhos de `AppIcon.appiconset` são gerados a partir do mesmo desenho.

### Ícone no GNOME (Linux)

No GNOME/Wayland o ícone não é lido apenas do binário: o sistema associa a
janela ao arquivo `.desktop` cujo nome é igual ao app ID (`com.termup.termup`).
Para registrar o app e o ícone no seu usuário, depois de compilar a versão
release rode:

```sh
tool/install_linux.sh
```

Ele copia o bundle para `~/.local/opt/termup`, cria o link
`~/.local/bin/termup`, instala `com.termup.termup.desktop` em
`~/.local/share/applications`, os ícones em `~/.local/share/icons/hicolor` e a
extensão do Nautilus em `~/.local/share/nautilus-python/extensions`.
O bundle também já leva `share/applications` e `share/icons` para quem for
empacotar o app.

### Abrir no Termup pelo Nautilus

Com `nautilus-python` instalado (`python3-nautilus` no Ubuntu/Debian,
`nautilus-python` no Fedora ou `python-nautilus` no Arch), o menu de contexto do
Nautilus ganha a opção **Abrir no TermUp**:

- no fundo da pasta atual: abre o Termup naquela pasta;
- sobre uma pasta selecionada: abre o Termup nela;
- sobre arquivos: abre o Termup na pasta que contém os arquivos;
- com várias pastas selecionadas: abre uma aba para cada pasta.

Depois de instalar ou atualizar a extensão, reinicie o Nautilus uma vez:

```sh
nautilus -q
```

O app também aceita o caminho pela linha de comando, então a extensão (ou
qualquer outro atalho) pode usar:

```sh
termup --directory /caminho/da/pasta
```

## Rodar

```sh
flutter pub get

flutter run -d linux
flutter run -d windows
flutter run -d macos
```

Requisitos: Flutter 3.22+ (Dart 3.4+). No Linux, o toolchain padrão do
`flutter doctor` (clang, cmake, ninja, pkg-config, libgtk-3-dev). No Windows, o
toolchain do Visual Studio com "Desktop development with C++".

## Estrutura

```
lib/
  main.dart               # app, abas, menu de contexto, TerminalView, atalhos
  terminal_controller.dart# pty + Terminal, shells, PWD, montagem dos comandos
  script_store.dart       # catálogo CRUD persistido em scripts.json
  script_drawer.dart      # drawer de scripts, formulários e lista
  files_drawer.dart       # explorador de arquivos (volumes, favoritos, layouts)
  favorites_store.dart    # favoritos persistidos em favorites.json
  workspace_store.dart    # abas, diretório e modo por aba em workspaces.json
  file_content.dart       # leitura/escrita local e via shell (texto/binário)
  markdown_drawer.dart    # visualizador Markdown
  code_viewer_drawer.dart # visualizador de código com syntax highlighting
  image_drawer.dart       # visualizador de imagens com carregamento preguiçoso
  video_drawer.dart       # visualizador de vídeo full width (mpv_kit/libmpv)
  native_locale.dart      # força LC_NUMERIC=C (requisito do libmpv)
  clipboard_store.dart    # área de transferência de arquivos (copiar/mover)
  clipboard_drawer.dart   # drawer para colar itens da área de transferência
  file_transfer.dart      # cópia/movimentação local e remota
  git_drawer.dart         # GitGUI (branches, stage, commit, push/pull)
  docker_drawer.dart      # Docker Compose (serviços, execução e edição)
  search_dialog.dart      # modal de pesquisa com expressão regular
  settings_store.dart     # configurações persistidas em settings.json
  settings_drawer.dart    # drawer Opções (Interface, Terminal, Integração)
  interface_theme.dart    # temas de cores da interface + parser JSON
  terminal_themes.dart    # presets de cores do terminal
  cli.dart                # pastas iniciais recebidas pela linha de comando
docs/                     # decisões de negócio e técnicas (contexto para LLMs)
assets/themes/            # temas predefinidos Escuro e Claro (JSON)
assets/icons/             # ícones vetoriais (Git e Docker)
assets/fonts/             # fontes de terminal embutidas + licenças OFL
linux/nautilus-python/termup.py # extensão "Abrir no TermUp" do Nautilus
tool/install_linux.sh     # instala bundle, ícone, .desktop e extensão
example_scripts/          # scripts de exemplo para cadastrar
test/
  widget_test.dart        # comandos gerados nos dois contextos
  script_store_test.dart  # CRUD e garantia de que os arquivos não são tocados
  settings_store_test.dart# persistência e normalização das configurações
  interface_theme_test.dart # leitura e validação dos temas JSON
  cli_test.dart           # leitura dos caminhos passados ao app
  favorites_store_test.dart # persistência e semeadura dos favoritos
  workspace_store_test.dart # persistência das abas e modos do workspace
  files_drawer_test.dart  # sidebar, layouts, favoritos e ações do explorador
  markdown_drawer_test.dart
  code_viewer_drawer_test.dart
  image_drawer_test.dart  # modo único e lista com carregamento preguiçoso
  video_drawer_test.dart  # extensões de vídeo e limitação em SSH
  clipboard_store_test.dart # limite, deduplicação e notificações da área de transferência
  file_transfer_test.dart # cópia/movimentação local e nomes únicos
  clipboard_drawer_test.dart # copiar/mover e conflito no drawer
  docker_drawer_test.dart # serviços, estados e edição do Compose
  git_path_test.dart
  pty_smoke_test.dart     # integração real (opt-in, veja abaixo)
```

## Catálogo de automações (CRUD)

Cada item do catálogo tem **nome**, **caminho do arquivo** e o **contexto de
execução** (`pwd` ou `script`). O formulário ocupa 100% da largura disponível,
limitado a 720 px. O catálogo fica em:

```
~/.config/termup/scripts.json
```

No drawer:

- **novo**: informa nome, caminho (absoluto ou `~/...`) e o contexto de
  execução de um arquivo que já existe;
- **editar** (ícone de lápis): troca nome, caminho e/ou contexto; o próprio
  formulário de edição tem o botão **EXCLUIR**;
- **excluir** (ícone de lixeira): remove o item da lista, com confirmação;
- **clicar no item**: envia o comando da automação para o pty ativo, usando o
  contexto gravado naquele registro.

Validações: nome obrigatório, caminho absoluto ou `~/...`, arquivo precisa
existir e não pode haver nome ou caminho duplicado.

### Os arquivos reais não são tocados

Criar, editar e excluir alteram **somente** o `scripts.json`. O app nunca cria,
sobrescreve ou apaga o arquivo apontado:

- excluir um item não apaga o arquivo da automação do disco;
- editar troca apenas nome/caminho do cadastro, nunca o conteúdo;
- o formulário e a confirmação de exclusão avisam isso explicitamente.

Os testes em `test/script_store_test.dart` criam um arquivo real, fazem
create/update/delete e verificam que conteúdo e existência permanecem intactos.

### Migração da pasta antiga

Na primeira execução, se `scripts.json` ainda não existe, o catálogo antigo de
`~/.config/flutter_term/scripts.json` é copiado e os arquivos de
`~/.config/flutter_term/scripts` são importados **uma única vez** (nome = nome
do arquivo sem extensão). Depois disso a pasta não é mais lida: a fonte de
verdade passa a ser o catálogo em `~/.config/termup`.

Exemplo do arquivo:

```json
{
  "version": 1,
  "scripts": [
    {
      "id": "s1700000000000000_0",
      "name": "deploy",
      "path": "/home/eu/bin/deploy.sh",
      "context": "script"
    }
  ]
}
```

## Abas de terminal

A faixa no topo tem uma aba por shell, no estilo Material: abas compactas
alinhadas à esquerda e indicador inferior na aba ativa, com altura de 40 px. O
texto da aba mostra o **nome da pasta atual** do shell (o caminho completo
aparece no tooltip), atualizado após cada comando. Novas abas são criadas pela
opção **TERMINAL** do menu de contexto e começam no diretório atual da aba ativa
(ou na home, se o caminho não existir localmente).

Cada aba tem um **pty/shell independente**; clicar em uma aba alterna o terminal
visível e mantém o buffer de cada shell. A aba ativa é fechada pela opção
**FECHAR** do menu de contexto (desabilitada quando há apenas uma aba).

A **barra de título da janela** mostra o caminho completo da aba ativa e
acompanha o `cd` do shell e a troca de abas.

Executar automações, **REINICIAR** e o foco do teclado atuam sempre na aba ativa.

## Drawer de automações (à direita)

Ocupa 100% da largura disponível, limitado a **720 px**. Abre pela opção
**AUTOMAÇÕES** do menu de contexto ou por `Ctrl+Shift+E`; fecha com `Esc` ou
clicando no scrim.
Ele entra deslizando da direita e o terminal continua visível (escurecido)
atrás.

Estrutura, inspirada em um painel lateral de dashboard:

- cabeçalho com o botão **adicionar** (o botão atualizar foi removido; a lista se
  atualiza sozinha quando a pasta muda);
- lista com uma linha por automação (ícone de event, nome e botão de configurações),
  separadas por divisórias; clique na linha executa, o botão de configurações abre
  direto o modal de edição e o caminho aparece no tooltip.

Ao executar, o drawer fecha e o foco volta ao terminal.

Como o catálogo aponta para arquivos locais, executar uma automação enquanto o shell
ativo está em uma sessão SSH envia o **conteúdo** da automação (em base64) para o
host remoto. Ele é gravado em um arquivo temporário em `/tmp`, executado no
diretório atual remoto e removido em seguida. O conteúdo da automação não é exibido
no terminal; apenas a saída da automação e uma linha curta de execução do arquivo
temporário.

## Workspace: terminal + explorador de arquivos

Cada aba tem um **workspace** próprio. O estado interno do workspace (diretório
atual e modo de exibição) é a fonte da verdade; o terminal e o explorador são
duas visualizações desse estado.

- Clicar na **aba ativa** alterna exclusivamente entre **Terminal** e
  **Explorador**; clicar em outra aba seleciona aquela aba. Cada aba guarda o
  seu modo.
- A mini aba **+** no fim da barra cria uma nova aba, iniciada no diretório do
  workspace atual.
- Navegar pelo explorador atualiza o diretório do workspace e envia `cd` ao
  shell da aba; `cd` feito no terminal também atualiza o explorador.
- O título da aba e o título da janela acompanham o diretório do workspace.
- Abas, diretório, modo e aba ativa são persistidos em
  `~/.config/termup/workspaces.json` e restaurados ao reabrir o app.
- O estado dos mini apps (GitGUI, Docker Compose, automações e opções) é
  mantido por aba.

No modo **Explorador**:

- **Barra lateral** com **Favoritos** (acima) e **Volumes**: clicar navega para
  a pasta/volume. Favoritos comuns são semeados e a lista é persistida.
- **Breadcrumb** no topo do painel direito, com segmentos clicáveis e ícone para
  a raiz.
- Visualizações **Grade** e **Lista** (ícone, nome e data de modificação),
  escolhidas no botão **Exibição** (olho), junto com mostrar/ocultar arquivos
  ocultos. As preferências ficam em `settings.json`.
- Clique abre pastas; arquivos Markdown, de código, imagens e vídeos abrem nos
  drawers próprios; os demais abrem **Propriedades**.
- Duplo clique em pastas, Markdown, código, imagens ou vídeos abre
  **Propriedades**.
- A barra inferior tem **Adicionar** (diretório, arquivo ou link simbólico),
  **Colar**, **Favoritos** e **Exibição**, além dos botões **GitGUI** e
  **Docker Compose**.
- Clique com o botão direito em um arquivo/pasta abre **COPIAR**, **MOVER** e
  **PROPRIEDADES**; o botão **Colar** abre o drawer da área de transferência,
  onde clicar em um item copia ou move para o diretório atual (com diálogo de
  conflito: cancelar, manter ambos ou substituir).
- O botão de fechar no breadcrumb ou `Esc` volta ao modo terminal.

### Favoritos

O botão **Favoritos** abre um modal com **Nome**, **Caminho** e a opção
**Pasta atual como favorita**. O ícone de estrela indica se a pasta atual já está
salva. Os favoritos ficam em:

```
~/.config/termup/favorites.json
```

### Visualizadores

- **Markdown** (`flutter_markdown_plus`), em drawer de até 1080 px.
- **Código** (`re_editor` + `re_highlight`), em drawer de até 1280 px.
- **Imagens** (PNG, JPG/JPEG, GIF, WebP, BMP), em modo **imagem única** ou
  **lista vertical**. Na lista, apenas a imagem central e as vizinhas ficam
  decodificadas; as demais são descarregadas do cache para limitar a memória.
- **Vídeo** (MP4, MKV, WebM, MOV, AVI, etc.) em drawer **full width** usando
  `mpv_kit_video` (libmpv), com play/pause, seek, volume/mudo e indicador de
  buffering. Reprodução local apenas; em SSH mostra aviso de limitação.

### GitGUI

O botão **GitGUI** (no explorador ou no menu de contexto do terminal) abre um
drawer sobre o workspace atual, usando o diretório da aba. Ele tem abas de
**branches** e **stage**, criação/commit, push/pull com escolha de remote e
argumentos, além do drawer de detalhes da branch.

### Docker Compose

O botão **Docker** (ao lado do GitGUI, ou no menu de contexto do terminal) procura
um arquivo Compose no diretório da aba (`compose.yaml/yml`,
`docker-compose.yaml/yml` e variantes) e abre um drawer sobre o workspace atual.

- Lista os serviços do `services:` com imagem e estado (**Rodando**, **Parado**,
  etc.), consultado via `docker compose ps`.
- Checkboxes selecionam serviços; as ações executam ou param os selecionados e há
  **Derrubar** (`docker compose down`) com confirmação.
- **Atualizar** recarrega o Compose e os estados.
- Clicar em um serviço abre um drawer de edição com **Imagem**, **Nome do
  container**, **Comando**, **Reinício**, **Portas**, **Ambiente** e **Volumes**.
  Ao salvar, apenas os campos alterados são aplicados ao YAML, preservando o
  restante do arquivo (via `yaml_edit`).
- Funciona local e em SSH.

### Sessões SSH

Quando o shell ativo está conectado por SSH (cliente `ssh` em primeiro plano), o
drawer consulta o `pwd` e a listagem **pelo próprio pty**, então os arquivos e o
caminho exibidos são os do host remoto.

No shell local, o caminho da aba/título vem de `/proc/<pid>/cwd`, sem executar
comandos extras. Em SSH, quando o texto do prompt muda, o app executa `pwd -P`
silenciosamente e compara com o último caminho; isso cobre `cd` remoto, `exit` e
a conexão SSH.

O modal **Propriedades** também funciona no host remoto:

- metadados via `stat` (GNU no Linux e BSD no macOS);
- renomear com `mv`;
- permissões com `chmod`;
- excluir arquivo com `rm -f` e pasta vazia com `rmdir`.

O shell remoto precisa ser compatível com comandos POSIX (`pwd`, `printf`, `[`,
`stat`, `mv`, `chmod`, `rm`, `rmdir`, globs).

## Contexto de execução (por automação)

Cada registro guarda o próprio contexto, escolhido no formulário de criar/editar.
O select mostra uma frase curta em vez da palavra-chave (ex.: "Executa dentro da
pasta da automação"):

| Contexto | Comando enviado ao pty                                |
| -------- | ----------------------------------------------------- |
| `pwd`    | `'/caminho/script.sh'` (no diretório atual do shell)  |
| `script` | `(cd -- '/pasta' && '/pasta/script.sh')`              |

O contexto `script` garante que arquivos vizinhos à automação sejam encontrados. No
Windows os comandos usam PowerShell (`Set-Location -LiteralPath ...; & ...`).

## Opções

A opção **OPÇÕES** do menu de contexto abre um drawer à direita com três abas:

- **Interface**: escolhe os temas predefinidos **Escuro** e **Claro** ou
  importa um tema de um arquivo JSON com as cores da interface. As cores valem
  para painel, abas, drawers, menus e diálogos; fontes e tamanhos da interface
  continuam fixos;
- **Terminal**: escolhe o esquema de cores (Termup, Dracula, Solarized Dark,
  Nord, Gruvbox Dark ou Claro), a fonte, o tamanho (10–32 px) e o shell. O campo
  de shell vazio usa o padrão do sistema; um nome de binário ou caminho completo
  usa o shell informado;
- **Integração**: mostra o status do atalho do GNOME, do ícone, da extensão do
  Nautilus e do suporte a `nautilus-python`. A instalação automática pela
  interface entra na próxima etapa; por enquanto use `tool/install_linux.sh`.

As configurações ficam em:

```
~/.config/termup/settings.json
```

Elas são carregadas na inicialização e salvas ao clicar em **APLICAR**. Cores e
fonte do terminal são aplicadas na hora. A troca de shell vale para novas abas;
use **REINICIAR** no menu do terminal para aplicar o shell novo na aba atual.

### Fontes do terminal

O app inclui três fontes monoespaçadas com licença SIL OFL, sem depender do
sistema:

- **JetBrains Mono**
- **Fira Code**
- **IBM Plex Mono**

Elas aparecem na lista de fontes do terminal e são carregadas do bundle do app.
As licenças completas ficam em `assets/fonts/licenses/`.

Também é possível importar fontes `.ttf` ou `.otf` pela aba **Terminal** em
**OPÇÕES → Fonte → IMPORTAR**. O arquivo é copiado para
`~/.config/termup/fonts/`, registrado em `settings.json` e carregado nas
próximas inicializações.

### Temas da interface (JSON)

Os temas predefinidos ficam em `assets/themes/termup-dark.json` e
`assets/themes/termup-light.json`. O mesmo formato pode ser importado pela aba
**Interface**:

```json
{
  "id": "meu-tema",
  "name": "Meu Tema",
  "colors": {
    "background": "#1A1025",
    "panel": "#241534",
    "tabBar": "#2E1B42",
    "tabHover": "#3B2355",
    "barHover": "#33204A",
    "surface": "#211330",
    "hover": "#2A1840",
    "line": "#4A2E66",
    "text": "#F5E9DA",
    "muted": "#B8A0D0",
    "accent": "#F2C14E",
    "danger": "#FF6B6B"
  }
}
```

Todas as chaves de `colors` são obrigatórias. As cores aceitam `#RRGGBB` ou
`#AARRGGBB` (e `bg` é aceito como alias de `background`). O tema importado é
guardado dentro do próprio `settings.json`, então continua disponível depois de
reiniciar o app.

## Atalhos

| Atalho                          | Ação                    |
| ------------------------------- | ----------------------- |
| `Ctrl+Shift+E` (`Cmd` no macOS) | abre/fecha o drawer     |
| `Ctrl+Shift+R` (`Cmd` no macOS) | reinicia o shell        |
| `Esc`                           | fecha o drawer/formulário|
| `Ctrl+Shift+C` / `Ctrl+Shift+V` | copiar / colar          |

## Menu de contexto do terminal

Clique com o **botão direito** no terminal para abrir o menu:

- **COPIAR**: copia o texto selecionado (seleção por arrastar); fica
  desabilitado quando não há seleção;
- **COLAR**: cola o conteúdo de texto da área de transferência no terminal,
  respeitando o bracketed paste do shell;
- **LIMPAR**: limpa a tela, o scrollback e redesenha o prompt no topo (envia
  `Ctrl+L` ao shell ativo);
- **PESQUISAR**: abre um modal com uma expressão regular e uma cor; as linhas
  do buffer que correspondem ficam destacadas com a cor escolhida. O padrão e a
  cor ficam na memória para a próxima busca; aplicar vazio remove o destaque e
  novos dados que chegam ao buffer recebem o destaque automaticamente;
- **AUTOMAÇÕES**: abre o drawer de automações;
- **GITGUI** / **DOCKER**: abrem os drawers sobre o workspace atual;
- **REINICIAR**: reinicia o shell ativo;
- **OPÇÕES**: abre o drawer de configurações;
- **FECHAR**: encerra a aba ativa (desabilitado quando há apenas uma).

## Como o `pwd` é descoberto

- **Linux:** `readlink /proc/<pid>/cwd` (preciso, sem configuração).
- **macOS:** `lsof -a -p <pid> -d cwd -Fn`.
- **Windows:** o prompt do PowerShell é instrumentado no startup para emitir
  `OSC 7` (`file://host/C:/...`), que o `xterm3` entrega em
  `onCurrentDirectoryChange`.
- Se o shell emitir `OSC 7` por conta própria, esse valor também é usado.

## Design

O terminal ocupa toda a área abaixo da faixa de abas. O drawer só aparece
quando chamado e desliza sobre o terminal, com scrim.

Tokens globais, centralizados em `lib/script_drawer.dart`:

| Token         | Valor |
| ------------- | ----- |
| padding       | 16 px |
| margem / gap  | 8 px  |
| fonte         | 16 px |
| raio          | 8 px (qualquer botão) |
| ícones        | 24 px |

Todos os controles clicáveis usam cursor `pointer`.

## Testes

```sh
flutter test
```

O teste de integração com pty real é opt-in (precisa da biblioteca nativa do
build Linux):

```sh
flutter build linux --debug
TERMUP_E2E=1 \
LD_LIBRARY_PATH=build/linux/x64/debug/bundle/lib \
  flutter test test/pty_smoke_test.dart
```

## Licença

MIT. Veja [LICENSE](LICENSE). As fontes embutidas têm licenças próprias (SIL
OFL) em `assets/fonts/licenses/`.
