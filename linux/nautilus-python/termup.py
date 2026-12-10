"""Nautilus integration: add "Abrir no TermUp" to the context menu."""

import os
import shutil
import subprocess
import sys

import gi

try:
    gi.require_version("Nautilus", "4.1")
except ValueError:
    gi.require_version("Nautilus", "4.0")

from gi.repository import GObject, Nautilus  # noqa: E402

APP_ID = "com.termup.termup"
MENU_LABEL = "Abrir no TermUp"
MENU_TIP = "Abrir esta pasta em uma nova janela do Termup"


def _candidate_executables():
    configured = os.environ.get("TERMUP_BIN")
    if configured:
        yield configured

    found = shutil.which("termup")
    if found:
        yield found

    home = os.path.expanduser("~")
    yield os.path.join(home, ".local", "bin", "termup")
    yield os.path.join(home, ".local", "opt", "termup", "termup")
    yield os.path.join(home, ".local", "opt", "termup", "bundle", "termup")
    yield "/usr/local/bin/termup"
    yield "/usr/bin/termup"


def _find_executable():
    for path in _candidate_executables():
        if path and os.path.isfile(path) and os.access(path, os.X_OK):
            return path
    return None


def _directory_for(path):
    if not path:
        return None
    path = os.path.abspath(path)
    if os.path.isdir(path):
        return path
    if os.path.isfile(path):
        return os.path.dirname(path)
    return None


def _directories_for_files(files):
    directories = []
    for file_info in files:
        location = file_info.get_location()
        path = location.get_path() if location is not None else None
        directory = _directory_for(path)
        if directory and directory not in directories:
            directories.append(directory)
    return directories


class TermupMenuProvider(GObject.GObject, Nautilus.MenuProvider):
    """Builds the Termup entry for selected files and for the folder background."""

    def _open(self, _menu, directories):
        executable = _find_executable()
        if executable is None:
            print(
                "Termup: executable not found; set TERMUP_BIN or add termup to PATH",
                file=sys.stderr,
            )
            return

        arguments = [executable]
        for directory in directories:
            arguments.extend(["--directory", directory])

        try:
            subprocess.Popen(
                arguments,
                cwd=directories[0],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
                close_fds=True,
            )
        except OSError as error:
            print(f"Termup: failed to launch: {error}", file=sys.stderr)

    def _menu_item(self, name, directories):
        item = Nautilus.MenuItem(
            name=name,
            label=MENU_LABEL,
            tip=MENU_TIP,
            icon=APP_ID,
        )
        item.connect("activate", self._open, directories)
        return item

    def get_file_items(self, files):
        if _find_executable() is None:
            return []
        directories = _directories_for_files(files)
        if not directories:
            return []
        return [self._menu_item("Termup::open-selection", directories)]

    def get_background_items(self, current_folder):
        if _find_executable() is None:
            return []
        location = current_folder.get_location()
        path = location.get_path() if location is not None else None
        directory = _directory_for(path)
        if directory is None:
            return []
        return [self._menu_item("Termup::open-background", [directory])]
