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

### BR-14 — Controles de exibição inline
- **Decisão:** não há modal **Exibição**; a barra de ações tem um grupo com
  três botões de alternância:
  - **Mostrar/ocultar arquivos ocultos** (ícone de olho / olho cortado; padrão:
    ocultos não exibidos).
  - **Exibir em lista** (layout de tabela).
  - **Exibir em grade** (layout de grade em linha).
- Os botões de layout funcionam como seleção exclusiva; o estado ativo destaca
  apenas a cor do ícone, mantendo o fundo normal do grupo. O botão de arquivos
  ocultos apenas alterna entre os ícones de olho visível/oculto, sem destacar em
  azul. As alterações são aplicadas e persistidas imediatamente, sem botões
  CANCELAR/SALVAR.
- **Persistência:** em `settings.json`, seção `files`:
  `"showHidden": bool`, `"layout": "inline" | "list"`.
- Arquivos/pastas ocultos são os que começam com `.`.

### BR-15 — Barra de ações do explorador
- **Decisão:** barra inferior **full width**, com os grupos centralizados, e botões em
  **grupos de botões agrupados** (borda externa única, divisórias internas,
  tamanho do conteúdo).
- **Grupos atuais (nesta ordem):**
  - Ferramentas: **GitGUI** e **Docker Compose** (ícones SVG), no começo da
    lista (primeiro grupo).
  - Ações: **Adicionar**, **Colar**, **Favoritos**.
  - Exibição: **Mostrar/ocultar ocultos**, **Exibir em lista**, **Exibir em
    grade**.
  - Grupo separado: **Conexões SSH** (`lan_rounded`).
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
  - Perfis em **Conexões SSH** (BR-38/BR-39) abrem sessões diretas quando
    clicados; o modo shell continua disponível como fallback para `ssh`
    digitado manualmente no terminal.

---

## 3. Visualizadores

### BR-19 — Visualizador Markdown
- Abre em drawer à direita com largura máxima **1080 px**.
- Renderizado com `flutter_markdown_plus`; links `http`, `https` e `mailto` são
  abertos no navegador do sistema.
- Imagens relativas são resolvidas a partir da pasta do arquivo apenas no modo
  local.

### BR-20 — Visualizador/editor de código
- Abre em drawer à direita com largura máxima **1280 px**.
- Usa `re_editor` + `re_highlight`, com detecção de linguagem por extensão/nome
  do arquivo e tema de destaque claro/escuro conforme o brilho da interface.
- **Editável:** o arquivo pode ser alterado no editor; a barra de caminho e a
  barra inferior foram removidas. Clicar com o botão direito abre
  imediatamente (sem animação) um menu de contexto com **Copiar**, **Colar** e
  **Salvar**, com cursor pointer nos itens; **Salvar** grava o conteúdo
  no arquivo local ou remoto (via shell/SFTP) e exibe erro em faixa no topo do
  editor em caso de falha.

### BR-21 — Visualizador de imagens
- Abre em drawer à direita com largura máxima **1280 px**.
- Dois modos no cabeçalho: **Imagem única** e **Lista de imagens**.
- A imagem tem margem (`Space.gap`) nos quatro lados e um padding de container:
  no modo **Imagem única** o padding é de `Space.gap` nos quatro lados (imagem
  fica a 16 px das bordas: 8 do container + 8 da margem); no modo **Lista de
  imagens** o padding é apenas horizontal (`Space.gap` à esquerda/direita),
  deixando 16 px nas laterais e 16 px entre imagens (8+8 verticais). A
  porcentagem de zoom (altura ou largura) inclui margem e padding no tamanho
  total.
- Na lista vertical, cada imagem é exibida inteira com a altura calculada pela
  configuração de zoom e as imagens ficam empilhadas uma embaixo da outra, cada
  uma com margem vertical e horizontal (`Space.gap`) para separar visualmente os
  itens (sem rolagem interna por item); o carregamento é **preguiçoso**: as
  imagens visíveis na viewport (com buffer) ficam carregadas; provedores distantes
  só são descarregados quando o cache passa de 24 imagens, evitando piscar ao
  rolar de volta.
- Sem barra de caminho e sem legendas sob a imagem; nome e contador
  `n / total` ficam apenas no cabeçalho do drawer.
- **Configuração de exibição:** ao alterar o zoom ou a base (altura/largura) no
  modo lista, a visualização carrega a primeira imagem da pasta no modo
  **Imagem única** e, depois que ela está carregada, volta programaticamente ao
  modo **Lista de imagens** com scroll no topo e contagem `1 / total`; no scroll
  contínuo a contagem segue a primeira imagem visível no topo. O botão na barra de título
  (`tune_rounded`, tooltip **Configuração de exibição**) abre um modal
  (560 px) com slider de zoom
  (10%–400%, padrão 100%) e rádios **Em relação à altura** (padrão) e
  **Em relação à largura**. Regra estrita: na base altura, a **altura da imagem**
  é `altura do drawer × porcentagem`; na base largura, a **largura da imagem** é
  `largura do drawer × porcentagem`; a outra dimensão segue a proporção real da
  imagem. O bloco tem exatamente o tamanho da imagem (borda sobreposta) e a
  imagem não é cortada por ele; se a imagem exceder a área do visualizador,
  aparecem barras de rolagem para alcançar o restante.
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
  de **play/pause**, barra de progresso/seek com tempo atual/total, **mudo**,
  **volume** e **repetir vídeo** (`loop-file`), indicador de buffering e estado
  “Finalizado”.
- Clicar em qualquer lugar sobre o vídeo alterna **play/pause** (quando o vídeo
  terminou, reinicia do início).
- Fecha por `Esc` ou pelo botão **fechar** da barra de título.
- **Somente arquivos locais**: em sessões SSH mostra uma mensagem centralizada
  informando que a reprodução de vídeo não é suportada.
- Falha ao iniciar o reprodutor ou abrir o vídeo mostra mensagem centralizada;
  erros durante a reprodução aparecem em uma faixa no topo do player.
- Ícone do arquivo de vídeo no explorador: `Icons.movie_outlined`.

### BR-23 — GitGUI
- Nome atual: **GitGUI** (antes “Gitools”).
- Abre como overlay sobre toda a janela (incluindo a barra de abas), usando o
  diretório do workspace; largura de 720 px.
- Conteúdo: abas **Branches**, **Stage** e **Remotos**, criação/commit,
  checkout, remoção de branch, **push/pull** com seleção de remote e
  argumentos, e drawer de detalhes da branch (largura máxima 1080 px).
- **Modal Nova Branch:** além do nome, tem o checkbox **Executar checkout**;
  desmarcado cria apenas a branch a partir da base, marcado cria e faz checkout
  nela (`git checkout -b`).
- **Aba Branches — baixar branch:** a barra inferior da aba tem o botão
  **BAIXAR**, que abre o modal **Baixar Branch** com seleção de remoto, nome da
  branch e checkboxes **Recriar branch** e **Executar checkout**.
  - O fetch (`+refs/heads/<branch>:refs/remotes/<remoto>/<branch>`) e a
    validação da branch remota acontecem **antes** de qualquer exclusão local.
  - Sem **Recriar branch**: mantém a branch local existente; se ela não existir,
    cria uma branch local de tracking a partir da remota.
  - Com **Recriar branch**: exige confirmação, apaga a branch local
    (`branch -D`) e recria de tracking a partir da remota. Se for a branch
    atual — inclusive quando é a única branch local — o HEAD é destacado
    temporariamente (`checkout --detach <remoto>/<branch>`), a branch local é
    apagada/recriada e o checkout volta para ela ao final; se o checkout
    destacado falhar, a branch local permanece intacta.
  - Com **Executar checkout**: após criar/manter a branch, executa checkout nela.
  - Erros de fetch, branch remota inexistente ou checkout sujo são exibidos no
    modal sem apagar a branch local.
- **Aba Remotos:** exibe os remotos configurados em uma **tabela** com
  cabeçalho **Nome** / **URL** (colunas alinhadas: ícone, nome com largura fixa
  de 140 px e URL ocupando o restante) e **linhas clicáveis**; a URL de push,
  quando difere, fica no tooltip. Clicar em um remoto abre o modal
  **Editar Remoto** para alterar nome, URL de fetch e URL de push opcional, ou
  **EXCLUIR** com confirmação. A barra inferior da aba tem o botão
  **ADICIONAR**, que abre o modal **Novo Remoto**. Operações usam
  `git remote add/rename/set-url/remove` e
  `git config remote.<nome>.pushurl`.
- Ícone: `assets/icons/git-scm.svg` (laranja do Git), também no menu de contexto
  e na barra do explorador.
- A barra de título tem o botão **Fechar** (não há botão Atualizar).
- O modal de exclusão de branch tem o checkbox **Forçar exclusão**: desmarcado
  usa `git branch -d`; marcado usa `git branch -D` e avisa que commits não
  mesclados podem ser perdidos.

### BR-24 — Docker Compose
- **Abertura:** botão **Docker** ao lado do GitGUI no explorador e no menu de
  contexto do terminal; overlay sobre toda a janela (incluindo a barra de
  abas), largura 720 px.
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
- **Seleção:** checkbox por serviço e checkbox geral (marcar/desmarcar todos),
  com cursor pointer ao passar o mouse.
- **Ações:** **Executar selecionados** (`up -d`), **Parar selecionados**
  (`stop`), **Derrubar** (`down`, com confirmação) e **Atualizar**.
  - **Executar todos / Parar todos** foram removidos por redundância com o
    checkbox geral + ações de selecionados.
  - **Parar** apenas para containers (continuam existindo); **Derrubar** remove
    containers e redes padrão do projeto.
- **Edição de serviço:** clicar na linha do serviço (fora do checkbox) abre
  um drawer à direita (largura máxima **720 px**) com:
  - **Imagem**, **Nome do container**, **Comando**, **Reinício**, **Portas**
    (uma por linha), **Ambiente** (`KEY=VALOR` por linha), **Volumes** (um por
    linha).
  - Ao salvar, apenas os campos alterados são aplicados ao YAML; campos
    esvaziados são removidos; o restante do arquivo é preservado.
  - O botão de editar na barra foi removido; o play individual da linha também
    foi removido (serviços são executados apenas pela barra de ações inferior).
- **Estado vazio de erro/sem compose:** texto centralizado, sem botão.
- **Título da barra:** ícone `docker.svg` + “Docker Compose” + fechar; botão
  Atualizar fica na barra de ações inferior.
- Funciona local e via SSH.

### BR-25 — Automações (scripts)
- Catálogo persistido em `~/.config/termup/scripts.json` com CRUD de **nome**,
  **caminho**, **contexto** (`pwd` ou `script`) e **variáveis de ambiente**.
- O app **não cria, sobrescreve nem apaga** o arquivo real da automação; apenas
  o catálogo é alterado.
- Execução:
  - `pwd`: envia o caminho absoluto entre aspas no diretório atual do shell.
  - `script`: entra na pasta do script e executa o arquivo.
  - Em SSH, envia o conteúdo do script em base64 para um arquivo temporário em
    `/tmp`, executa no diretório remoto e remove o temporário.
  - As **variáveis de ambiente** cadastradas no formulário são aplicadas apenas
    à execução do script (prefixo de ambiente no comando local ou remoto).
- No modal de automação, **Variáveis de ambiente** fica acima de **Contexto**;
  as opções de contexto são **Executar no shell** (`pwd`) e **Executar na pasta**
  (`scriptDirectory`).
- O input **Caminho** do modal de automação tem botão de ícone de pasta dentro
  do próprio input para selecionar o arquivo de script no seletor do sistema.
- O modal de editar/criar automação tem a seção **Variáveis de ambiente**, com
  pares nome/valor e sem botões de adicionar/remover: sempre há um par vazio no
  final, um novo par vazio é adicionado automaticamente quando o par anterior é
  preenchido e um par deixado totalmente em branco é removido automaticamente;
  nomes inválidos ou repetidos são recusados com mensagem no próprio modal.
- Migração única de `~/.config/flutter_term/` para `~/.config/termup/`.
- O formulário de automação ocupa até 720 px (com rolagem vertical).
- O drawer de automações abre por `Ctrl+Shift+E` ou menu de contexto; a barra de
  título tem apenas o botão **Fechar**, e o botão **ADICIONAR** fica na barra
  de botões inferior do drawer.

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
- **Links no terminal:** clicar em um link OSC 8 ou URL `http(s)://`/`www.`
  detectada no buffer abre o link no navegador/aplicativo padrão do sistema
  (`xdg-open` no Linux, `open` no macOS, `cmd /c start` no Windows). Ao passar
  o mouse sobre o link, ele recebe sublinhado e o cursor vira pointer.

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
  - Conexões SSH → `lan_rounded`

### BR-32 — Ícones SVG e marca
- GitGUI usa `assets/icons/git-scm.svg` (laranja `#F05133`).
- Docker usa `assets/icons/docker.svg` (azul `#2497ED`).
- Ícones SVG são sempre renderizados dentro de uma caixa quadrada de 24 px,
  preservando a proporção da arte com `BoxFit.contain`; o SVG do Docker, por
  não ser quadrado, não altera a largura dos botões nem o alinhamento dos
  textos.
- Ícones mantêm a cor de marca quando habilitados; quando desabilitados, são
  tingidos com a cor `muted` do tema.
- O nome “Gitools” foi substituído por **GitGUI** em toda a interface e
  documentação.

### BR-33 — Larguras máximas de modais e drawers

| Elemento | Largura máxima |
| --- | --- |
| Modal Adicionar (arquivo/pasta/símbolo) | 480 px |
| Modal Favorito | 560 px |
| Modal Configuração de exibição da imagem | 560 px |
| Modal nova/editar conexão SSH | 720 px |
| Modal excluir conexão SSH | 560 px |
| Modal remoto Git (novo / editar / excluir) | 560 px |
| Modal Baixar Branch / confirmar recriação | 560 px |
| Modal confirmação de host key SSH | 560 px |
| Modais senha / autenticação adicional SSH | 480 px |
| Modal Propriedades / Excluir | 720 px |
| Formulário de automação | 720 px |
| Drawer de edição de serviço (Docker) | 720 px |
| Drawer de Automações / Opções | 720 px |
| Overlay GitGUI | 720 px |
| Overlay Docker Compose | 720 px |
| Drawer de branch (GitGUI) | 1080 px |
| Visualizador Markdown | 1080 px |
| Visualizador de código / imagens | 1280 px |
| Visualizador de vídeo | Full width (100% da janela) |
| Drawer Área de transferência | 720 px |
| Drawer Conexões SSH | 720 px |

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

### BR-40 — Drawers e overlays acima da barra de abas
- **Decisão:** todos os drawers, overlays e rotas de visualização abrem sobre
  **toda a janela**, cobrindo também a barra de abas (topo até a base).
- O scrim de cada overlay cobre a barra de abas; clicar nela fecha o drawer.
- Vale para Automações, Opções, GitGUI, Docker Compose, visualizadores, Área de
  transferência, Conexões SSH e drawers internos (branch, edição de serviço).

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
- **Local x SSH:** usa `dart:io` no modo local, comandos shell (`cp -a`, `mv`,
  `rm -rf`) no SSH via shell e **SFTP** em conexões SSH diretas. Copiar/mover
  entre local e remoto é permitido quando a ponta remota é uma sessão SSH
  direta: local→remoto usa a sessão da aba de destino; remoto→local usa a
  sessão guardada no item da área de transferência. Cópia mantém o item;
  movimentação remove o item e apaga a origem só depois do sucesso. Em SSH via
  shell (sem sessão direta) ou com sessão de origem encerrada, a transferência é
  bloqueada com mensagem.
- **Feedback:** adicionar um item pelo menu de contexto não exibe toast; o
  drawer não mostra status de sucesso no rodapé ao copiar/mover (o rodapé fica
  restrito a erros/validações). O explorador recarrega a pasta após a operação.
- **Estado vazio:** texto centralizado “A área de transferência está vazia.”.

---

## 7. Conexões SSH

### BR-38 — Drawer de conexões SSH (perfis e conexão)
- **Decisão:** o botão **Conexões SSH** no grupo de ferramentas da barra de
  ações do explorador abre o drawer **Conexões SSH** à direita (até 720 px).
- **Lista:** cada conexão mostra o **nome** e o destino (`usuário@host`,
  acrescido de `:porta` quando a porta não é 22). Clicar na linha **conecta**;
  o ícone de lápis abre a edição. Durante a conexão a linha mostra
  “Conectando…”; em falha o drawer permanece aberto com a mensagem de erro.
  As conexões são ordenadas por nome.
- **Adicionar/editar:** botão **ADICIONAR** na barra de botões inferior do
  drawer abre o modal **Nova conexão SSH**; a edição usa **Editar conexão SSH**.
  A barra de título tem apenas o botão **Fechar**. Campos:
  - **Nome** (obrigatório);
  - **Host** (obrigatório, sem espaços);
  - **Usuário** (opcional, sem espaços; na conexão usa o usuário local se
    vazio);
  - **Porta** (1–65535, padrão 22);
  - **Chave privada**: caminho do arquivo, com botão de ícone de pasta dentro
    do próprio input para escolher o arquivo no seletor do sistema, sem efeito
    de hover. O texto de ajuda abaixo informa que aceita PEM/OpenSSH, com ou
    sem senha.
  Senhas não são armazenadas; chaves PEM/OpenSSH podem ser usadas com ou sem
  senha.
- **Transferências:** a área de transferência aceita itens locais e remotos e
  permite copiar/mover entre local e SSH direto (nos dois sentidos) via SFTP,
  com as mesmas regras de conflito (CANCELAR/MANTER AMBOS/SUBSTITUIR).
- **Excluir:** o modal de edição tem **EXCLUIR**, com diálogo de confirmação.
- **Estado vazio:** texto centralizado “Nenhuma conexão SSH configurada.”.
- **Persistência:** `~/.config/termup/ssh_connections.json`, formato
  `{"version": 1, "connections": [...]}`.

### BR-39 — Sessão SSH direta e workspace SSH
- **Decisão:** clicar em uma conexão configurada abre uma sessão SSH direta
  via `dartssh2` e cria uma **nova aba de workspace SSH**, sem substituir o
  workspace local atual nem remover o fallback de SSH pelo shell.
- **Verificação de host:**
  - usa `~/.ssh/known_hosts` no formato OpenSSH;
  - host conhecido com a mesma chave é aceito;
  - host desconhecido abre modal com host, porta, tipo e fingerprint SHA-256;
    confirmar salva a chave em `known_hosts`, cancelar aborta;
  - chave alterada ou revogada bloqueia a conexão por segurança (nunca
    desabilita a verificação).
- **Autenticação:**
  - usa a chave configurada ou, se vazia, tenta `~/.ssh/id_ed25519`,
    `id_ecdsa` e `id_rsa`;
  - aceita chaves privadas em **PEM** (PKCS#8 `PRIVATE KEY` RSA/EC/Ed25519,
    PKCS#1 `RSA PRIVATE KEY`, SEC1 `EC PRIVATE KEY`, e `ENCRYPTED PRIVATE KEY`
    PBES2 com PBKDF2 + AES-CBC/3DES) e **OpenSSH** (`OPENSSH PRIVATE KEY`),
    incluindo PEM legado criptografado (AES-CBC/3DES);
  - chave criptografada pede senha (até 3 tentativas), sem salvar;
  - senha e `keyboard-interactive`/2FA são pedidos em modal apenas quando o
    servidor solicitar, também sem persistência;
  - timeouts: 15 s handshake, 30 s autenticação, keepalive de 30 s.
- **Aba SSH:** título `Conexão — diretório`, diretório inicial `$HOME` remoto,
  shell com PTY `xterm-256color`; fechar a aba encerra shell e cliente. O shell
  sincroniza o diretório do workspace como nas demais abas.
- **Arquivos e mini apps:** no modo SSH direto, o explorador e os
  visualizadores (Markdown, código, imagens) usam SFTP; copiar/mover no mesmo
  host, GitGUI e Docker Compose usam canais `exec` independentes do terminal.
  Copiar/mover entre local e remoto é feito por **SFTP em streaming** (arquivos
  e pastas recursivas, preservando links simbólicos), nos dois sentidos, quando
  a ponta remota é uma sessão SSH direta (BR-37). Vídeo remoto continua
  indisponível nesta versão.
- **Queda e reconexão:** quando a conexão cai, o workspace mostra “Conexão SSH
  desconectada” com os botões **FECHAR** (fecha a aba; se for a última, abre uma
  aba local na home) e **RECONECTAR**, ambos com a mesma largura via `Expanded`;
  não há reconexão automática.
- **Persistência sem segredos:** `workspaces.json` guarda `sshConnectionId`,
  `sshConnectionName`, diretório e view da aba SSH; ao abrir o app ela é
  restaurada desconectada e só conecta quando o usuário pedir. Senhas e
  passphrases nunca são salvas.

---

## 8. Decisões revertidas (não reintroduzir sem novo pedido)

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
| Botão play individual na linha do serviço Docker | Removido; execução apenas pela barra inferior |
| Botão Atualizar no título do GitGUI | Removido; título tem botão Fechar |
| Botão “Pesquisar novamente” no Docker sem Compose | Removido (só mensagem) |
| Barra de caminho no drawer Docker Compose | Removida |
| Modal Adicionar com 720 px | Revertido para 480 px; 720 px é do drawer de edição de serviço |
| Botão Limpar no cabeçalho da área de transferência | Removido; remoção é por item |
| Rótulo “Destino” na barra de caminho da área de transferência | Removido; mostra apenas o caminho |
| Toast ao adicionar item à área de transferência | Removido |
| Status de sucesso no rodapé da área de transferência | Removido; rodapé só para erros/validações |
| Modal Exibição com checkbox/rádios e CANCELAR/SALVAR | Substituído por grupo inline de 3 botões (ocultos/Lista/Grade) |
