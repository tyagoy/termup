# Decisões de negócio e produto

Decisões de UX, fluxo, regras de tela, nomenclatura e limites de produto.
Cada item tem um identificador `BR-xx` para ser citado em discussões e prompts.

---

## 1. Produto, abas e workspace

### BR-01 — Termup é um explorador de arquivos com terminal e mini apps
- **Decisão:** o produto não é apenas um terminal; o foco é um **workspace** que
  combina explorador de arquivos, terminal e mini apps (GitGUI, Docker Compose,
  Automações, visualizadores etc.).
- **Implicações:** o explorador tem o mesmo peso do terminal; decisões de layout
  e navegação devem favorecer o fluxo de arquivos + terminal conectados.

### BR-02 — Cada aba é um workspace independente
- **Decisão:** cada aba tem sua própria sessão de shell, seu diretório atual, seu
  modo de visualização (terminal ou explorador) e seu estado de mini apps.
- **Implicações:** trocar de aba não deve misturar diretório, histórico de
  navegação ou mini app aberto de outra aba.

### BR-03 — O estado interno do workspace é a fonte da verdade
- **Decisão:** o diretório atual é um estado interno do workspace. Terminal e
  explorador são apenas visualizações desse estado.
- **Implicações:**
  - O explorador não é dono do caminho; ele recebe o caminho e notifica
    navegação.
  - O shell pode mudar de diretório por conta própria (`cd`); essa mudança é
    tratada como um evento que atualiza o estado interno.
  - Título da aba, título da janela, explorador e mini apps leem o workspace.

### BR-04 — Alternância exclusiva terminal/explorador pela aba ativa
- **Decisão:** clicar na **aba ativa** alterna entre o modo Terminal e o modo
  Explorador de arquivos. Clicar em uma aba inativa apenas seleciona aquela aba.
- **Implicações:**
  - Não existem mais botões separados de alternância na barra de abas.
  - A aba não exibe ícone de modo; o tooltip informa o caminho, o modo atual e,
    na aba ativa, “clique para alternar”.
  - A alternância é exclusiva: um modo ocupa a área do workspace; não é split
    view.
  - No explorador, fechar pelo “X” do breadcrumb ou pressionar `Esc` (sem mini
    app aberto) volta ao terminal.

### BR-05 — Nova aba pela mini aba “+”
- **Decisão:** a barra de abas tem uma mini aba apenas com o ícone `+`, que cria
  uma nova aba e a ativa. A nova aba começa no diretório do workspace atual, em
  modo terminal.
- **Implicações:** a opção **TERMINAL** foi removida do menu de contexto do
  terminal. A opção **ARQUIVOS** também foi removida desse menu (o explorador é
  acessado clicando na aba ativa).

### BR-06 — Persistência das abas e restauração
- **Decisão:** abas, aba ativa, diretório e modo de cada aba são persistidos em
  `~/.config/termup/workspaces.json` e restaurados ao reabrir o app.
- **Implicações:**
  - Diretórios persistidos que não existem localmente caem para a pasta home.
  - Diretórios passados por linha de comando (ex.: extensão do Nautilus) são
    adicionados como novas abas, preservando as abas restauradas.
  - Caminhos remotos de SSH não são restaurados como abas remotas; ao reiniciar,
    o shell é local.

### BR-07 — Títulos acompanham o diretório do workspace
- **Decisão:** o título da aba (nome da pasta atual) e o título da janela
  (caminho completo) acompanham o diretório do workspace.
- **Implicações:** navegar no explorador ou mudar de diretório no terminal
  atualiza ambos.

---

## 2. Explorador de arquivos

### BR-08 — Explorador em tela cheia no modo explorador
- **Decisão:** o explorador ocupa a área inteira do workspace (abaixo da barra
  de abas), com barra lateral de 260 px à esquerda e painel de conteúdo flexível
  à direita.
- **Implicações:** não é mais um drawer lateral sobre o terminal. Mini apps
  abrem por cima do workspace.

### BR-09 — Navegação conectada entre explorador e terminal
- **Decisão:** navegar pelo explorador atualiza o diretório do workspace e envia
  `cd` ao shell da aba; `cd` no terminal atualiza o diretório do workspace e o
  explorador.
- **Implicações:**
  - O botão **Aplicar no shell** foi removido do explorador (é redundante).
  - O shell pode estar executando um programa em primeiro plano quando um `cd`
    é enviado; isso é inerente ao modelo conectado.
  - O botão **+** cria novas abas no diretório atual do workspace.

### BR-10 — Sidebar: Favoritos acima de Volumes
- **Decisão:** a barra lateral esquerda tem os grupos **Favoritos** (primeiro) e
  **Volumes** (depois). Clicar em um item navega para o caminho correspondente.
- **Volumes — regras de filtragem:**
  - Locais vêm de `/proc/self/mounts`; remotos de `cat /proc/mounts` via shell.
  - Ignora filesystems pseudo (`proc`, `sysfs`, `tmpfs`, `devpts`, etc.).
  - Ignora subvolumes btrfs (`subvol=`/`subvolid=`) exceto `/` e `/home`.
  - Ignora caminhos de sistema: `/boot`, `/etc`, `/usr`, `/var`, `/opt`, `/srv`,
    `/root`, `/tmp`, `/run`, `/snap`, `/proc`, `/sys`, `/dev` (e subcaminhos).
  - No modo local exige que o mountpoint seja um diretório real.
  - Inclui `/home`, `/media/*`, `/run/media/*`, `/mnt/*`, filesystems de rede
    (`nfs`, `nfs4`, `cifs`, `smb3`, `fuse.sshfs`) e montagens extras no nível
    raiz (ex.: `/data`).
  - No macOS, fallback para “Sistema” e “Home”.

### BR-11 — Favoritos
- **Decisão:** favoritos são persistidos em `~/.config/termup/favorites.json`,
  com pastas comuns semeadas na primeira execução.
- **Regras do modal “Favorito”** (aberto pelo botão de estrela):
  - Campos **Nome** e **Caminho** (absoluto; em SSH exige caminho POSIX
    absoluto).
  - Checkbox **Pasta atual como favorita**: marcado adiciona/atualiza o favorito;
    desmarcado remove a pasta atual dos favoritos.
  - O ícone do botão é estrela preenchida quando a pasta atual já é favorita e
    estrela vazada caso contrário.
- **SSH:** favoritos apontando para a home local são rebaseados para o `$HOME`
  remoto; caminhos absolutos fora da home permanecem iguais.

### BR-12 — Breadcrumb
- **Decisão:** o topo do painel direito mostra o caminho em segmentos clicáveis,
  com ícone de raiz (`storage`) no primeiro segmento e separador `›` discreto.
- **Regras visuais:**
  - Separador `›` em monoespaçada, 16 px, cor `muted`, padding lateral de 2 px,
    marcado como decorativo (`ExcludeSemantics`).
  - Segmentos com área de clique de 40 px de altura e padding de 8 px.
  - O estilo **grouped buttons** já foi testado no breadcrumb e foi **revertido**:
    o breadcrumb não tem contorno/grupo externo.
  - Botão de fechar à direita (volta ao terminal).

### BR-13 — Modos de visualização: Grade e Lista
- **Decisão:** o explorador oferece dois layouts:
  - **Grade** — ícone ao lado do nome, célula de 252 × 40 px, uma linha.
  - **Lista** — tabela com cabeçalho fixo: ícone, **Nome** e **Modificado**
    (coluna à direita). Data no formato `AAAA-MM-DD HH:MM` (hora local) ou `—`
    quando indisponível.
- **Removidos:** a opção de grade de ícones grandes (ícones de 96 px acima do
  nome) e o antigo rótulo “Grade padrão” (virou apenas “Grade”).

### BR-14 — Configurações de exibição (botão de olho)
- **Decisão:** o botão de olho abre o modal **Exibição**; ele não alterna
  diretamente os arquivos ocultos e usa sempre o ícone de olho.
- **Conteúdo do modal:**
  - Checkbox **Mostrar arquivos ocultos** (padrão: desmarcado).
  - Rádios **Grade** e **Lista**.
  - Botões **CANCELAR** / **SALVAR**.
- **Persistência:** em `settings.json`, seção `files`:
  `"showHidden": bool`, `"layout": "inline" | "list"`.
- Arquivos/pastas ocultos são os que começam com `.`.

### BR-15 — Barra de ações do explorador
- **Decisão:** barra inferior **full width**, alinhada à direita, com botões em
  **grupos de botões agrupados** (borda externa única, divisórias internas,
  tamanho do conteúdo).
- **Grupos atuais:**
  - Ações: **Adicionar**, **Colar**, **Favoritos**, **Exibição**.
  - Ferramentas: **GitGUI** e **Docker Compose** (ícones SVG).
- **Espaçamentos:** padding superior/inferior/direito de 8 px, padding esquerdo
  de 16 px; altura dos botões 48 px; separação entre grupos de 8 px.
- **Removidos:** botão **Subir** (navegação é por sidebar/breadcrumb/pastas) e
  botão **Aplicar no shell**.

### BR-16 — Modal Adicionar
- **Decisão:** o botão **Adicionar** abre um modal com tipo (**Diretório**,
  **Arquivo**, **Símbolo**), **Nome** e, para símbolo, **Destino**.
- **Regras:** não permite nome duplicado; cria localmente ou via shell remoto.
- **Dimensão:** largura máxima **480 px**, altura máxima 640 px.
  (Uma tentativa de levar o modal de adição para 720 px foi revertida quando o
  pedido real era o drawer de edição de serviço do Docker.)

### BR-17 — Ações sobre arquivos
- **Clique em pasta:** navega para a pasta.
- **Clique em arquivo:**
  - Markdown (`.md`, `.markdown`, `.mdown`, `.mkd`) → visualizador Markdown.
  - Imagem (`PNG`, `JPG/JPEG`, `GIF`, `WebP`, `BMP`) → visualizador de imagens.
  - Vídeo (extensões da BR-22) → visualizador de vídeo.
  - Código (extensões reconhecidas pelo visualizador; inclui `.svg` como XML) →
    visualizador de código.
  - Demais → modal **Propriedades**.
- **Duplo clique:** abre **Propriedades** para pastas, Markdown, imagens,
  vídeos e arquivos de código.
- **Clique com o botão direito:** abre menu com **COPIAR**, **MOVER** e
  **PROPRIEDADES**; os dois primeiros adicionam o item à área de transferência
  (BR-37).
- **Propriedades:** metadados, renomear, permissões POSIX (dono/grupo/outros:
  ler/escrever/executar), salvar e excluir. Funciona local e em SSH
  (`stat`, `mv`, `chmod`, `rm`, `rmdir`).

### BR-18 — Sessões SSH
- **Decisão:** com um cliente SSH em primeiro plano no shell ativo, o
  explorador, os mini apps e os visualizadores operam no host remoto pelo
  próprio pty.
- **Regras:**
  - Listagem, leitura, escrita, permissões e execução usam comandos POSIX.
  - O shell remoto precisa suportar `pwd`, `printf`, `[`, `stat`, `mv`,
    `chmod`, `rm`, `rmdir`, globs e `base64`.
  - Caminhos locais não são misturados com caminhos remotos.

---

## 3. Visualizadores

### BR-19 — Visualizador Markdown
- Abre em drawer à direita com largura máxima **1080 px**.
- Renderizado com `flutter_markdown_plus`; links `http`, `https` e `mailto` são
  abertos no navegador do sistema.
- Imagens relativas são resolvidas a partir da pasta do arquivo apenas no modo
  local.

### BR-20 — Visualizador de código
- Abre em drawer à direita com largura máxima **1280 px**.
- Usa `re_editor` + `re_highlight`, com detecção de linguagem por extensão/nome
  do arquivo e tema de destaque claro/escuro conforme o brilho da interface.
- Somente leitura.

### BR-21 — Visualizador de imagens
- Abre em drawer à direita com largura máxima **1280 px**.
- Dois modos no cabeçalho: **Imagem única** e **Lista de imagens**.
- Na lista vertical, cada imagem ocupa uma “página” da altura disponível; o
  carregamento é **preguiçoso**: apenas a imagem atual e as vizinhas
  (anterior/próxima) ficam carregadas; ao rolar, as que saem da janela são
  descarregadas do cache.
- Contador `n / total`; nome e caminho acompanham a imagem atual.
- Limite de decodificação: **2048 px de largura**.
- Funciona local e via SSH.

---

## 4. Mini apps

### BR-22 — Visualizador de vídeo
- Abre em um drawer **full width** (largura e altura totais da janela) ao clicar
  em um arquivo de vídeo no explorador; duplo clique abre **Propriedades**.
- Formatos reconhecidos: `.mp4`, `.m4v`, `.mkv`, `.webm`, `.mov`, `.avi`,
  `.wmv`, `.flv`, `.mpg`, `.mpeg`, `.ogv`, `.3gp`, `.m2ts`, `.vob`
  (`.ts` e `.mts` continuam no visualizador de código para não conflitar com
  TypeScript).
- Reprodução com `mpv_kit_video` (libmpv): inicia automaticamente, com controles
  de **play/pause**, barra de progresso/seek com tempo atual/total, **mudo** e
  **volume**, indicador de buffering e estado “Finalizado”.
- Fecha por `Esc` ou pelo botão **fechar** da barra de título.
- **Somente arquivos locais**: em sessões SSH mostra uma mensagem centralizada
  informando que a reprodução de vídeo não é suportada.
- Falha ao iniciar o reprodutor ou abrir o vídeo mostra mensagem centralizada;
  erros durante a reprodução aparecem em uma faixa no topo do player.
- Ícone do arquivo de vídeo no explorador: `Icons.movie_outlined`.

### BR-23 — GitGUI
- Nome atual: **GitGUI** (antes “Gitools”).
- Abre como overlay sobre o workspace atual (terminal ou explorador), usando o
  diretório do workspace; largura de 720 px.
- Conteúdo: abas de **branches** e **stage**, criação/commit, checkout,
  remoção de branch, **push/pull** com seleção de remote e argumentos, e drawer
  de detalhes da branch (largura máxima 1080 px).
- Ícone: `assets/icons/git-scm.svg` (laranja do Git), também no menu de contexto
  e na barra do explorador.

### BR-24 — Docker Compose
- **Abertura:** botão **Docker** ao lado do GitGUI no explorador e no menu de
  contexto do terminal; overlay sobre o workspace atual, largura 820 px.
- **Descoberta do arquivo:** procura no diretório do workspace arquivos
  `*.yml`/`*.yaml` com “compose” no nome, priorizando `compose.yaml`,
  `compose.yml`, `docker-compose.yaml`, `docker-compose.yml`. Se houver mais de
  um, há seletor no cabeçalho.
- **Sem arquivo Compose:** mostra apenas uma mensagem centralizada, sem ícone e
  sem botão (mesmo padrão do GitGUI quando a pasta não é repositório).
- **Lista de serviços:** nome, imagem e estado:
  - **Rodando** (verde), **Reiniciando/Pausado** (accent), **Morto** (danger),
    **Criado/Parado** (muted); estado inicial **Verificando…**.
  - O estado vem de `docker compose ps --all`; serviços sem container aparecem
    como **Parado**; o tooltip mostra o status detalhado do Docker.
- **Seleção:** checkbox por serviço e checkbox geral (marcar/desmarcar todos).
- **Ações:** **Executar selecionados** (`up -d`), **Parar selecionados**
  (`stop`), **Derrubar** (`down`, com confirmação) e **Atualizar**.
  - **Executar todos / Parar todos** foram removidos por redundância com o
    checkbox geral + ações de selecionados.
  - **Parar** apenas para containers (continuam existindo); **Derrubar** remove
    containers e redes padrão do projeto.
- **Edição de serviço:** clicar na linha do serviço (fora do checkbox/play) abre
  um drawer à direita (largura máxima **720 px**) com:
  - **Imagem**, **Nome do container**, **Comando**, **Reinício**, **Portas**
    (uma por linha), **Ambiente** (`KEY=VALOR` por linha), **Volumes** (um por
    linha).
  - Ao salvar, apenas os campos alterados são aplicados ao YAML; campos
    esvaziados são removidos; o restante do arquivo é preservado.
  - O botão de editar na barra foi removido; o play individual continua na linha.
- **Estado vazio de erro/sem compose:** texto centralizado, sem botão.
- **Título da barra:** ícone `docker.svg` + “Docker Compose” + fechar; botão
  Atualizar fica na barra de ações inferior.
- Funciona local e via SSH.

### BR-25 — Automações (scripts)
- Catálogo persistido em `~/.config/termup/scripts.json` com CRUD de **nome**,
  **caminho** e **contexto** (`pwd` ou `script`).
- O app **não cria, sobrescreve nem apaga** o arquivo real da automação; apenas
  o catálogo é alterado.
- Execução:
  - `pwd`: envia o caminho absoluto entre aspas no diretório atual do shell.
  - `script`: entra na pasta do script e executa o arquivo.
  - Em SSH, envia o conteúdo do script em base64 para um arquivo temporário em
    `/tmp`, executa no diretório remoto e remove o temporário.
- Migração única de `~/.config/flutter_term/` para `~/.config/termup/`.
- O formulário de automação ocupa até 720 px.
- O drawer de automações abre por `Ctrl+Shift+E` ou menu de contexto.

### BR-26 — Opções
- Drawer com abas **Interface**, **Terminal** e **Integração**.
- **Interface:** temas Escuro, Claro ou importação de JSON de tema.
- **Terminal:** esquema de cores (Termup, Dracula, Solarized Dark, Nord, Gruvbox
  Dark, Claro), fonte, tamanho 10–32 px, shell e importação de fontes.
- **Integração:** status do atalho GNOME, ícone, extensão do Nautilus e
  `nautilus-python`.
- Alterações são salvas ao clicar em **APLICAR**; cores/fonte do terminal são
  aplicadas na hora; troca de shell vale para novas abas e para **REINICIAR**.
- O estado “drawer aberto” é por aba (em memória).

### BR-27 — Busca no terminal
- Modal com expressão regular e cor de destaque; linhas correspondentes do
  buffer são marcadas em tempo real; padrão e cor ficam em memória na sessão;
  busca vazia remove os destaques.

### BR-28 — Menu de contexto do terminal
Itens atuais (2 divisórias, 10 ações):
1. **COPIAR** (desabilitado sem seleção), **COLAR**, **LIMPAR**, **PESQUISAR**
2. **AUTOMAÇÕES**, **GITGUI**, **DOCKER**
3. **REINICIAR**, **OPÇÕES**, **FECHAR** (desabilitado com uma única aba)

- **GITGUI** e **DOCKER** usam seus ícones SVG (originais coloridos).
- **ARQUIVOS** e **TERMINAL** foram removidos do menu: explorador é acessado
  clicando na aba ativa; nova aba pela mini aba `+`.

### BR-29 — Integração com o sistema
- Extensão do Nautilus adiciona **Abrir no TermUp** no menu de contexto (fundo
  da pasta, pasta selecionada, arquivos ou múltiplas pastas → múltiplas abas).
- CLI aceita `--directory <caminho>` (ou caminhos posicionais via
  `launchDirectories`).
- Instalação Linux via `tool/install_linux.sh`: bundle em
  `~/.local/opt/termup`, link em `~/.local/bin/termup`, `.desktop`
  (`com.termup.termup`), ícones e extensão do Nautilus.

---

## 5. Aparência, tema e padronização

### BR-30 — Tema escuro e tema claro por inversão de luminância
- **Escuro:** `background #141619`, `panel #191C20`, `tabBar #141619`,
  `hover/tabHover/barHover #2A2E34`, `surface #1F2227`, `line #30353D`,
  `text #D7DEE8`, `muted #9A9A9A`, `accent #7DD3FC`, `danger #E06C75`.
- **Claro:** a ordem de luminância é exatamente invertida:
  `background/tabBar #FFFFFF`, `panel #F7F9FC`, `surface #EDF1F6`,
  `hover/tabHover/barHover #E3E9F1`, `line #D5DDE7`, `muted #667085`,
  `text #1F2937`, `accent #0969DA`, `danger #D92D20`.
- **Seleção de linha:** no escuro é mais escura que o fundo do grupo (bg
  escurecido 35%); no claro é mais clara (bg clareado 65%).
- **Scrim:** véu claro no tema escuro; véu escuro no tema claro.
- **Status Git:** tons de verde/roxo/amarelo adaptados para contraste no tema
  claro (`#1A7F37`, `#8250DF`, `#9A6700`).

### BR-31 — Títulos de todos os drawers têm ícone
- Ícone à esquerda, 24 px, cor `muted`, seguido de espaçamento 8 px e título:
  - Arquivos → `folder_outlined`
  - Automações → `bolt_rounded`
  - GitGUI → `git-scm.svg`
  - Branch → `account_tree_rounded`
  - Opções → `settings_rounded`
  - Docker Compose → `docker.svg`
  - Editar serviço → `edit_outlined`
  - Markdown → `article_outlined`
  - Código → `code_rounded`
  - Imagem → `image_outlined`
  - Vídeo → `movie_outlined`
  - Área de transferência → `content_paste_rounded`

### BR-32 — Ícones SVG e marca
- GitGUI usa `assets/icons/git-scm.svg` (laranja `#F05133`).
- Docker usa `assets/icons/docker.svg` (azul `#2497ED`).
- Ícones mantêm a cor de marca quando habilitados; quando desabilitados, são
  tingidos com a cor `muted` do tema.
- O nome “Gitools” foi substituído por **GitGUI** em toda a interface e
  documentação.

### BR-33 — Larguras máximas de modais e drawers

| Elemento | Largura máxima |
| --- | --- |
| Modal Adicionar (arquivo/pasta/símbolo) | 480 px |
| Modal Exibição (ocultos/layout) | 480 px |
| Modal Favorito | 560 px |
| Modal Propriedades / Excluir | 720 px |
| Formulário de automação | 720 px |
| Drawer de edição de serviço (Docker) | 720 px |
| Drawer de Automações / Opções | 720 px |
| Overlay GitGUI | 720 px |
| Overlay Docker Compose | 820 px |
| Drawer de branch (GitGUI) | 1080 px |
| Visualizador Markdown | 1080 px |
| Visualizador de código / imagens | 1280 px |
| Visualizador de vídeo | Full width (100% da janela) |
| Drawer Área de transferência | 720 px |

### BR-34 — Padrão dos botões de modal
- Botões de ação de rodapé (CANCELAR/SALVAR etc.) têm altura mínima de 48 px,
  padding horizontal de 16 px, rodapé com padding de 16 px e espaçamento de 8 px
  entre botões — o mesmo padrão em todos os modais, inclusive no drawer de
  edição de serviço do Docker.

### BR-35 — Mensagens de estado vazio
- Mensagens de “não encontrado” em drawers (ex.: Docker sem Compose, GitGUI sem
  repositório) usam texto centralizado, sem ícone e sem botão.

### BR-36 — Idioma e tokens visuais
- Textos da interface em **português (pt-BR)**, com rótulos técnicos em
  maiúsculas quando seguem o padrão dos menus.
- Tokens globais: `Space.pad = 16`, `Space.gap = 8`, `Type.base = 16`,
  `Corner.radius = 8`, `IconSize.base = 24`, `Palette.mono = 'monospace'`.

---

## 6. Área de transferência (copiar e mover arquivos)

### BR-37 — Clipboard de arquivos com operação por item
- **Decisão:** o botão **Colar** na barra de ações do explorador abre o drawer
  **Área de transferência** (à direita, até 720 px), mostrando o diretório de
  destino atual (barra de caminho sem rótulo) e uma **lista finita** (máximo 20
  itens, em memória, compartilhada entre abas).
- **Adição de itens:** clique com o botão direito em um arquivo/pasta abre o
  menu com **COPIAR**, **MOVER** e **PROPRIEDADES**. O item entra no topo da
  lista com o modo escolhido; readicionar o mesmo caminho atualiza o modo e o
  move para o topo; acima de 20 itens os mais antigos são descartados.
- **Lista:** cada item mostra apenas o **nome** do arquivo/pasta; o caminho
  completo aparece no tooltip ao passar o mouse sobre o item.
- **Execução:** clicar em um item copia ou move para o diretório atual conforme
  o modo. Cópia mantém o item na lista; movimentação bem-sucedida remove o
  item. Há botão de remover por item com efeito hover (o botão de limpar tudo
  foi removido).
- **Conflitos:** nunca sobrescreve silenciosamente. Se o destino existir, um
  diálogo oferece **CANCELAR**, **MANTER AMBOS** (`arquivo (1).ext` ou
  `pasta (1)`) e **SUBSTITUIR**. Copiar para a mesma pasta gera automaticamente
  um nome livre; mover para a mesma pasta avisa que o item já está lá.
- **Segurança:** impede copiar/mover uma pasta para dentro dela mesma.
- **Local x SSH:** usa `dart:io` no modo local e comandos shell (`cp -a`, `mv`,
  `rm -rf`) no modo SSH; itens de um contexto não podem ser colados no outro
  (local ↔ SSH é bloqueado com mensagem).
- **Feedback:** o drawer mostra mensagem de sucesso/erro e o explorador
  recarrega a pasta após a operação.
- **Estado vazio:** texto centralizado “A área de transferência está vazia.”.

## 7. Decisões revertidas (não reintroduzir sem novo pedido)

| Decisão antiga | Estado atual |
| --- | --- |
| Explorador como drawer lateral | Explorador é uma visualização do workspace da aba |
| Botões de alternância Terminal/Explorador à direita da barra de abas | Alternância pelo clique na aba ativa |
| Ícone de modo na aba | Aba mostra apenas o nome da pasta |
| Opção ARQUIVOS no menu de contexto do terminal | Removida |
| Opção TERMINAL no menu de contexto do terminal | Removida (nova aba pela mini aba `+`) |
| Botão Aplicar no shell no explorador | Removido (navegação já sincroniza o shell) |
| Botão Subir no explorador | Removido |
| Estilo grouped buttons no breadcrumb | Revertido; breadcrumb com segmentos soltos e separador `›` |
| Grade de ícones grandes (96 px acima do texto) | Removida; restam Grade e Lista |
| Rótulo “Grade padrão” | Renomeado para “Grade” |
| Botão de editar YAML / botão de editar serviço no Docker | Removidos; edição ao clicar no serviço |
| Botões Executar todos / Parar todos no Docker | Removidos (seleção geral + selecionados) |
| Botão “Pesquisar novamente” no Docker sem Compose | Removido (só mensagem) |
| Barra de caminho no drawer Docker Compose | Removida |
| Modal Adicionar com 720 px | Revertido para 480 px; 720 px é do drawer de edição de serviço |
| Botão Limpar no cabeçalho da área de transferência | Removido; remoção é por item |
| Rótulo “Destino” na barra de caminho da área de transferência | Removido; mostra apenas o caminho |
