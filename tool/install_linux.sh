#!/usr/bin/env bash
# Installs the Termup Linux bundle into the user's local prefix together with
# the .desktop entry and hicolor icons. GNOME/Wayland uses the desktop entry
# (matched by the com.termup.termup app id) to render the window icon.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
BUNDLE="${1:-$REPO_DIR/build/linux/x64/release/bundle}"
APP_DIR="${TERMUP_INSTALL_DIR:-$HOME/.local/opt/termup}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
BIN_HOME="${XDG_BIN_HOME:-$HOME/.local/bin}"
DESKTOP_ID="com.termup.termup"

if [[ ! -x "$BUNDLE/termup" ]]; then
  echo "Bundle release não encontrado em $BUNDLE" >&2
  echo "Execute 'flutter build linux --release' ou informe o caminho do bundle." >&2
  exit 1
fi

echo "Instalando Termup em $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$(dirname -- "$APP_DIR")"
cp -a "$BUNDLE" "$APP_DIR"

mkdir -p "$DATA_HOME/applications" "$BIN_HOME"
sed "s|^Exec=.*|Exec=\"$APP_DIR/termup\"|" \
  "$REPO_DIR/linux/$DESKTOP_ID.desktop" \
  > "$DATA_HOME/applications/$DESKTOP_ID.desktop"
chmod 644 "$DATA_HOME/applications/$DESKTOP_ID.desktop"

for icon in "$REPO_DIR"/linux/icons/hicolor/*/apps/$DESKTOP_ID.png; do
  relative="${icon#"$REPO_DIR/linux/icons/hicolor/"}"
  install -Dm644 "$icon" "$DATA_HOME/icons/hicolor/$relative"
done
install -Dm644 "$REPO_DIR/assets/icon/termup.png" \
  "$DATA_HOME/pixmaps/$DESKTOP_ID.png"

# A local hicolor theme needs an index.theme for icon cache tooling and for
# older GTK versions to consider the directory a valid icon theme.
if [[ ! -f "$DATA_HOME/icons/hicolor/index.theme" &&
      -f /usr/share/icons/hicolor/index.theme ]]; then
  install -Dm644 /usr/share/icons/hicolor/index.theme \
    "$DATA_HOME/icons/hicolor/index.theme"
fi

ln -sfn "$APP_DIR/termup" "$BIN_HOME/termup"

# Nautilus integration: "Abrir no TermUp" in the context menu.
if command -v nautilus >/dev/null 2>&1; then
  install -Dm644 "$REPO_DIR/linux/nautilus-python/termup.py" \
    "$DATA_HOME/nautilus-python/extensions/termup.py"
fi

if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$DATA_HOME/applications" >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f -t "$DATA_HOME/icons/hicolor" >/dev/null 2>&1 || true
fi

echo "Pronto. Abra 'Termup' no menu de aplicativos ou execute: $BIN_HOME/termup"
if command -v nautilus >/dev/null 2>&1 && pgrep -x nautilus >/dev/null 2>&1; then
  echo "Reinicie o Nautilus para carregar o menu de contexto: nautilus -q"
fi
