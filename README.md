# EngineX Stems GUI for Windows

<p align="center"><img src="payload/icons/enginex-stems.svg" width="150" alt="EngineX Stems logo"></p>

A native Windows desktop application and graphical installer for generating and managing Engine DJ Stems. The GUI is built with Qt 6 / PySide6 and uses the official Windows x64 EngineX-OS worker package for library analysis, Stems generation, and copying Stems between drives.

**Supported systems:** Windows 10 22H2 (build 19045) and Windows 11, x64.  
**Project:** Windows-only, x64.

> **Unofficial community project:** EngineX Stems GUI for Windows is independently developed and is not an official EngineX product. It is not affiliated with, endorsed by, or maintained by Cd1s or the EngineX-OS project. This repository is the place to report issues with this GUI and its Windows installer. For the upstream EngineX-OS worker itself, visit [Cd1s/EngineX-OS](https://github.com/Cd1s/EngineX-OS).

The Linux edition is maintained separately in the [EngineX-Stems-GUI repository](https://github.com/jacekruf/EngineX-Stems-GUI).

The Apple Silicon macOS community preview is maintained separately in the [EngineX-Stems-GUI-macOS repository](https://github.com/jacekruf/EngineX-Stems-GUI-macOS).

## Features

- Generate Stems for an Engine DJ library on a mounted drive.
- List and analyse playlists before rendering.
- Copy existing Stems from another Engine DJ library/drive.
- Choose Auto or PyTorch processing and Standard or High quality.
- Select specific playlist IDs, or leave the field blank to include all playlists.
- Split work into the entire library, halves, or thirds.
- Optionally create High Stems for tracks that already have Stems.
- Follow the current track, overall completion percentage, and worker messages.
- Switch between light and dark appearance with the small sun/moon control at the top-right of the application header; the selected theme is remembered for the next launch.
- Open the separate **Live progress** window only when needed; activity is collected while the window is hidden.
- Cancel a running job; after cancellation, the GUI refreshes the target drive's playlist list.
- Install Start menu and optional desktop shortcuts with the new EngineX Stems icon.
- Complete uninstaller that removes the dedicated app installation and shortcuts while preserving shared Python runtimes, worker environments, and model caches.

The GUI is the Windows desktop front end. Audio separation and library operations are performed by the official EngineX-OS Windows worker scripts.

## Requirements

- Windows 10 22H2 (build 19045) or Windows 11, 64-bit.
- x64 processor and a graphical Windows desktop session.
- Internet connection during installation for missing prerequisites, the official EngineX-OS package, and Python GUI packages.
- An accessible, mounted drive containing an Engine DJ library for library operations.

The installer uses Windows PowerShell 5.1 and Windows Forms, which are included with Windows 10/11. A separate .NET Desktop Runtime or PowerShell 7 installation is not required.

## Installation

1. Download this repository using **Code → Download ZIP** and extract it to a normal folder. Do not run the installer from inside the ZIP archive.
2. Double-click `install-windows.bat` as your normal Windows user. Do not run it as Administrator unless Windows explicitly requests elevation for a missing Microsoft runtime.
3. The graphical installer checks your Windows version and x64 architecture, detects installed prerequisites, and installs only missing components.
4. Leave the optional EngineX package field blank to download the latest stable official Windows x64 package automatically. The installer reads that release's `SHA256SUMS.txt` and verifies the exact package checksum before extraction. Alternatively, select an already extracted Windows EngineX-OS package.
5. Choose the application destination and start installation.
6. Launch **EngineX Stems** from the Start menu or optional desktop shortcut.

## Automatic prerequisite detection

The installer checks the computer before downloading anything:

| Component | Behaviour |
|---|---|
| Python 3.13 x64 | Detects a compatible installed interpreter and launcher; downloads the official Python installer only when needed. |
| Python launcher (`py.exe`) | Checks registered interpreter installations and common user/system locations. |
| PySide6 Essentials | Installs into a private GUI virtual environment; does not modify a system Python environment. |
| .NET Framework 4.8 | Checks the installed Windows Framework release and installs the Microsoft runtime only if required. |
| Microsoft Visual C++ x64 runtime | Checks the installed 2015–2022 runtime and installs the Microsoft redistributable only if missing. |
| EngineX-OS worker | Downloads the latest stable Windows x64 package and verifies it against that release's checksum manifest. |

The GUI's private Python environment is stored under `%LOCALAPPDATA%\EngineX-Stems-GUI\gui-venv`. The EngineX worker maintains its own environment and model cache under `%USERPROFILE%\.enginex-stems`. Large PyTorch/Demucs packages and model files are prepared by the worker when the first processing job requires them, not bundled in the GUI installer.

All downloaded Python and EngineX archives are SHA-256 checked. Microsoft prerequisite installers are checked for a valid Microsoft Authenticode signature before execution.

## EngineX-OS release updates and package verification

The installer queries the latest stable release of [Cd1s/EngineX-OS](https://github.com/Cd1s/EngineX-OS/releases/latest), selects the Windows x64 installer asset, downloads the `SHA256SUMS.txt` belonging to that same release, and verifies the package against the checksum line for its exact filename. Draft and prerelease releases are not selected. If the release metadata is available but the Windows package or its checksum is missing, ambiguous, or invalid, installation stops rather than accepting an unverified archive.

A known-good r10 package/checksum is retained only as a fallback when the GitHub latest-release API cannot be reached at all. A successful API response with invalid or incomplete release data does not silently fall back to an older package.

## Using the application

1. Connect the Engine DJ drive and make sure Windows has mounted it.
2. Open **EngineX Stems**.
3. Select the folder containing the Engine DJ library.
4. Choose **List / analyze only**, **Generate Stems**, or **Copy Stems from another drive**.
5. For generation, select the processing engine, quality, playlist IDs, and processing part.
6. Review the job confirmation and start processing.
7. Follow the track and overall progress in the main window.

Make sure you select the correct target and source drives. A track interrupted during rendering may have incomplete Stems and may need to be rendered again.

## Detailed progress window

The separate **Live progress** window stays hidden when a job starts. The application continues collecting activity in the background. Click **Show detailed progress** whenever you want to inspect the log. Opening or closing this window does not pause the Stems job.

The activity log reports useful stages such as:

- Engine DJ database reading, library scanning, playlist analysis, and existing-Stems checks.
- Number of tracks selected and current playlist/track.
- HTDemucs model loading and the actual PyTorch execution device reported by the worker (for example, CPU or NVIDIA CUDA).
- Audio decoding, separation progress as audio windows complete, and approximate progress where duration information is available.
- Encoding, writing the `.stems` file, and updating the library's Stems index.

**Understanding high CPU usage:** when PyTorch reports that it selected the CPU, high CPU utilisation is expected during HTDemucs inference. The detailed log explains that the processor is actively separating audio and reports progress as work completes. On supported NVIDIA systems, the worker can use CUDA. AMD GPU acceleration is not currently enabled in this Windows build; AMD hardware will use the worker's available fallback (normally CPU) unless upstream EngineX adds a supported backend.

Both log panels follow new messages vertically while preserving the horizontal scroll position, so long commands do not force the view to the right. You can still scroll manually in either direction.

## Windows paths and logs

- Application and worker files: `%LOCALAPPDATA%\Programs\EngineX Stems` by default (the destination can be changed in the installer).
- Private GUI Python environment: `%LOCALAPPDATA%\EngineX-Stems-GUI\gui-venv`.
- EngineX worker environment and model cache: `%USERPROFILE%\.enginex-stems`.
- Installer log: `%TEMP%\EngineX-Stems-GUI-Windows-Installer.log`.
- Uninstaller log: `%TEMP%\EngineX-Stems-GUI-Uninstall.log`.

## Uninstall

Use **Uninstall EngineX Stems** from the Start menu, or run:

```powershell
<installation-folder>\uninstall-enginex-stems.ps1
```

After confirmation, a separate cleanup helper runs outside the installation directory, closes EngineX GUI/worker processes associated with that installation, waits for the uninstaller to exit, and removes the dedicated application folder and shortcuts. It also removes the private GUI Python environment when possible.

Shared Python runtimes, Microsoft system runtimes, the EngineX worker environment, downloaded AI models, and user music/library data are intentionally left in place. This prevents removing shared components or generated Stems data that may still be in use.

## Project layout

```text
EngineX-Stems-GUI-Windows/
├── README.md
├── LICENSE
├── install-windows.bat
├── windows/
│   └── Install-EngineX-Stems-Windows.ps1
├── payload/
│   ├── enginex_stems_qt.py
│   ├── enginex_stems_progress_worker.py
│   └── icons/
│       ├── enginex-stems.svg
│       └── enginex-stems.ico
└── screenshots/
```

## Testing status

**EngineX-OS v5.4.0.6 tested successfully:** The Windows installer successfully downloaded and installed the official v5.4.0.6 Windows x64 package. The GUI launched successfully, and Stems rendering completed successfully using the updated worker.

The Windows installer and application have also been exercised on a Windows 10 Pro x64 laptop (build 19045), including installation, Stems generation, and the deferred uninstaller. The detailed activity window and log-scrolling behaviour are included in this project version.

Testing across different Windows editions, GPU models, and audio libraries is still encouraged; please include the Windows installer/uninstaller log when reporting a problem.

## Licence

This repository's GUI source, Windows installer, scripts, documentation, and included screenshots are licensed under **GNU General Public License v3.0 or any later version (GPL-3.0-or-later)**. See [LICENSE](LICENSE) for the complete text.

The EngineX-OS worker package is downloaded from [Cd1s/EngineX-OS](https://github.com/Cd1s/EngineX-OS) during installation. That separate upstream package remains subject to its own licence and notices; this repository does not relicense or bundle it.
