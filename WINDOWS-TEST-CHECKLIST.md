# EngineX Stems GUI for Windows — Test Checklist

Supported target: Windows 10 22H2 (build 19045) or Windows 11, x64.

## Installation

- [ ] Extract the repository ZIP to a normal folder.
- [ ] Run `install-windows.bat` as the normal user.
- [ ] Confirm Windows version and x64 architecture detection.
- [ ] Confirm already-installed Python, .NET Framework, and Visual C++ runtimes are detected and skipped.
- [ ] If Python is missing, confirm Python 3.13 x64 downloads, installs, and passes direct interpreter validation.
- [ ] Confirm the latest stable EngineX-OS Windows package and matching `SHA256SUMS.txt` checksum are selected and verified.
- [ ] Confirm PySide6 Essentials is installed into the private GUI environment.
- [ ] Confirm installation, Start menu shortcut, and optional desktop shortcut complete successfully.
- [ ] Confirm the new EngineX Stems icon appears in the installer window, Start menu/desktop shortcuts, and app window.

## Application

- [ ] Launch EngineX Stems from the Start menu.
- [ ] Confirm the Windows UI contains no Linux/KDE-specific startup information.
- [ ] Select an Engine DJ library and run **List / analyze only**.
- [ ] Run a short Standard-quality Stems job on a test playlist.
- [ ] Confirm the separate **Live progress** window stays closed when the job starts.
- [ ] Click **Show detailed progress** and confirm it shows activity captured before opening.
- [ ] Confirm logs identify the selected model, actual execution device, current track, separation progress, encoding/writing, and index update when those stages are reported by the worker.
- [ ] Close and reopen the detailed progress window without interrupting rendering.
- [ ] Confirm both log panes follow incoming messages vertically while preserving their horizontal scroll positions.
- [ ] Confirm Cancel stops the worker and the playlist list refreshes afterwards.
- [ ] Confirm generated Stems appear under the Engine DJ library's `.enginex\stems` folder and are recognised by the target device.
- [ ] Test High quality separately if desired.
- [ ] Test Copy Stems from another drive using distinct source and destination libraries.

## Uninstall

- [ ] Run **Uninstall EngineX Stems** from the Start menu.
- [ ] Test while the GUI is open and confirm the uninstaller closes only processes associated with this installation.
- [ ] Confirm the deferred cleanup helper removes the application folder and shortcuts without a folder-in-use error.
- [ ] Confirm shared Python runtimes, worker environment/models, and music/library data are preserved.
- [ ] If cleanup fails, inspect `%TEMP%\EngineX-Stems-GUI-Uninstall.log`.

## Diagnostic logs

- Installer: `%TEMP%\EngineX-Stems-GUI-Windows-Installer.log`
- Python setup: `%TEMP%\EngineX-Python-3.13-install.log`
- Uninstaller: `%TEMP%\EngineX-Stems-GUI-Uninstall.log`
