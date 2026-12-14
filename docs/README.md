# Documentação de decisões — Termup

Esta pasta reúne as decisões de **negócio** e **técnicas** que definem o Termup
no estado atual. O objetivo é servir como contexto estável para pessoas e LLMs
que forem evoluir o projeto, evitando reintroduzir escolhas já descartadas.

Atualizado em: 2026-12-14.

## Como usar este contexto

- Leia `business-decisions.md` antes de propor mudanças de produto, UX, fluxo,
  nomenclatura ou regras de tela.
- Leia `technical-decisions.md` antes de mexer em arquitetura, estado,
  persistência, I/O, dependências, testes ou build.
- Se o código divergir destes documentos, o **código é a fonte de verdade**;
  atualize a documentação junto com a mudança.
- Decisões marcadas como **revertidas** não devem ser reintroduzidas sem um novo
  pedido explícito.

## Estado atual em resumo

- App Flutter Desktop (Linux, Windows e macOS) com abas de shell independentes
  (`flutter_pty` + `xterm3`).
- Cada aba é um **workspace** com estado interno próprio: diretório atual
  (fonte da verdade do caminho), modo de visualização (`terminal` ou
  `explorer`), estado dos mini apps e sessão de shell.
- Terminal e explorador de arquivos são duas visualizações do mesmo workspace.
  A alternância é exclusiva e acontece ao clicar na aba ativa.
- Mini apps: **GitGUI**, **Docker Compose**, **Automações** (scripts) e
  **Opções**; visualizadores de **Markdown**, **código**, **imagens** e **vídeo**;
  e área de transferência interna para copiar/mover arquivos.
- Configuração e dados do usuário em `~/.config/termup/`:
  - `settings.json` — terminal, tema da interface e preferências do explorador;
  - `favorites.json` — favoritos do explorador;
  - `workspaces.json` — abas, aba ativa, diretório e modo de cada aba;
  - `scripts.json` — catálogo de automações;
  - `fonts/` — fontes importadas pelo usuário.
- Versão no `pubspec.yaml`: `1.1.0+2`. A última release publicada é `v1.1.0`
  (pode estar atrás do `main`).

## Mapa dos documentos

| Documento | Conteúdo |
| --- | --- |
| [`business-decisions.md`](business-decisions.md) | Regras de negócio, UX, fluxos, nomenclatura, telas e limites de produto (`BR-xx`). |
| [`technical-decisions.md`](technical-decisions.md) | Arquitetura, estado, persistência, bibliotecas, formatos, sincronização, testes e release (`TD-xx`). |

## Mapa rápido de arquivos

| Arquivo | Responsabilidade |
| --- | --- |
| `lib/main.dart` | App, abas/workspaces, alternância terminal/explorador, overlays de mini apps, foco, menu de contexto, busca e títulos da janela. |
| `lib/workspace_store.dart` | Persistência de abas, diretório, modo e aba ativa em `workspaces.json`. |
| `lib/terminal_controller.dart` | PTY + `xterm3`, shells, detecção de `pwd` local/remoto, comandos silenciosos, `restart(directory:)`. |
| `lib/files_drawer.dart` | Exploração de arquivos (visão controlada pelo workspace): sidebar, favoritos, volumes, breadcrumb, grade/lista, modais de criar/favoritos/exibição/propriedades. |
| `lib/favorites_store.dart` | Favoritos persistidos e semeadura inicial. |
| `lib/file_content.dart` | Leitura/escrita de texto e binário local ou via shell remoto. |
| `lib/markdown_drawer.dart` | Visualizador Markdown (`flutter_markdown_plus`). |
| `lib/code_viewer_drawer.dart` | Visualizador de código (`re_editor` + `re_highlight`). |
| `lib/image_drawer.dart` | Visualizador de imagens com lista vertical e carregamento preguiçoso. |
| `lib/video_drawer.dart` | Visualizador de vídeo full width com `mpv_kit_video` (libmpv). |
| `lib/clipboard_store.dart` | Modelo e store em memória da área de transferência de arquivos (copiar/mover, até 20 itens). |
| `lib/clipboard_drawer.dart` | Drawer da área de transferência: cola itens no diretório atual e resolve conflitos. |
| `lib/file_transfer.dart` | Operações de cópia/movimentação local (`dart:io`) e remota (shell). |
| `lib/native_locale.dart` | Força `LC_NUMERIC=C` via FFI (requisito de criação do libmpv). |
| `lib/git_drawer.dart` | GitGUI: branches, stage, commit, push/pull, detalhes da branch. |
| `lib/docker_drawer.dart` | Docker Compose: descoberta do arquivo, serviços, estados, execução e edição via YAML. |
| `lib/script_drawer.dart` / `lib/script_store.dart` | Automações (catálogo, formulário, execução) e tokens visuais (`Space`, `Type`, `Corner`, `IconSize`, `Palette`). |
| `lib/settings_store.dart` | Modelo e persistência de `settings.json`. |
| `lib/settings_drawer.dart` | Drawer Opções (Interface, Terminal, Integração). |
| `lib/interface_theme.dart` | Paleta da interface (`InterfaceColors` como `ThemeExtension`), temas JSON e fallback. |
| `lib/terminal_themes.dart` | Presets de cores do terminal. |
| `lib/cli.dart` | Diretórios passados por linha de comando. |
| `assets/themes/` | Temas de interface Escuro e Claro (JSON). |
| `assets/icons/` | Ícones SVG de Git (`git-scm.svg`) e Docker (`docker.svg`). |

## Fluxo de dados do diretório (visão de pássaro)

1. O estado interno de cada aba (`_TerminalTab.directory` em `lib/main.dart`) é
   a fonte da verdade do diretório.
2. O terminal (shell) começa no diretório do workspace. Quando o shell muda de
   pasta (`cd`, script, SSH), o `TerminalController` notifica e o workspace
   sincroniza seu diretório (usando `lastObservedDirectory` para não aceitar
   leituras defasadas).
3. O explorador recebe `path` e `onNavigate`. clicar em uma pasta chama
   `onNavigate`; o workspace atualiza o diretório e envia `cd` ao shell da aba.
4. Aba ativa, título da janela, explorador e mini apps leem o diretório do
   workspace.
