#!/usr/bin/env python3
"""Qt desktop application for managing EngineX Stems."""
# SPDX-License-Identifier: GPL-3.0-or-later
from __future__ import annotations

import json
import os
import re
import shlex
import time
import shutil
import subprocess
import sys
from pathlib import Path

from PySide6.QtCore import Qt, QProcess, QProcessEnvironment, QTimer, QSettings
from PySide6.QtGui import QIcon, QFontDatabase, QTextCursor, QFont
from PySide6.QtWidgets import (
    QApplication, QMainWindow, QDialog, QWidget, QVBoxLayout, QHBoxLayout, QGridLayout,
    QGroupBox, QLabel, QComboBox, QLineEdit, QPushButton, QCheckBox,
    QProgressBar, QPlainTextEdit, QFileDialog, QMessageBox,
    QToolButton,
)

APP_DIR = Path(__file__).resolve().parent
IS_WINDOWS = os.name == "nt"
WORKER = APP_DIR / ("run-home-worker.ps1" if IS_WINDOWS else "run-home-worker.sh")
GUI_WORKER = APP_DIR / "run-home-worker-gui.ps1"
PROGRESS_WORKER = APP_DIR / "enginex_stems_progress_worker.py"
DRIVE_SCRIPT = APP_DIR / "drive_stems.py"
POWERSHELL = shutil.which("powershell.exe") or shutil.which("powershell")


def append_plain_text_following_tail(editor: QPlainTextEdit, text: str) -> None:
    """Append a log entry, follow new messages vertically, and never auto-pan right.

    An independent document cursor avoids moving the editor's visible text cursor.
    After insertion, the vertical scrollbar is moved to the newest entry, while the
    horizontal scrollbar is restored to the user's previous position. This keeps
    long commands from pulling the log to the far right.
    """
    horizontal_bar = editor.horizontalScrollBar()
    horizontal_position = horizontal_bar.value()

    document = editor.document()
    cursor = QTextCursor(document)
    cursor.movePosition(QTextCursor.MoveOperation.End)

    # A newly-created/cleared document already contains one empty paragraph.
    # Fill it for the first entry; later entries start a new paragraph.
    if not document.isEmpty() or document.blockCount() > 1:
        cursor.insertBlock()
    cursor.insertText(str(text))

    # New log entries should always remain visible at the bottom. Do not let the
    # document cursor or a long unwrapped line change the horizontal view.
    editor.verticalScrollBar().setValue(editor.verticalScrollBar().maximum())
    horizontal_bar.setValue(horizontal_position)


def application_stylesheet(theme: str) -> str:
    """Return a consistent light or dark palette for all application windows."""
    if theme == "dark":
        return """
            QWidget {
                background-color: #202124;
                color: #e8eaed;
            }
            QMainWindow, QDialog {
                background-color: #202124;
            }
            QGroupBox {
                border: 1px solid #4a4d52;
                border-radius: 6px;
                margin-top: 10px;
                padding: 10px 8px 8px 8px;
                font-weight: 600;
            }
            QGroupBox::title {
                subcontrol-origin: margin;
                left: 10px;
                padding: 0 5px;
                color: #d7dae0;
            }
            QLineEdit, QComboBox, QPlainTextEdit {
                background-color: #292a2d;
                color: #f1f3f4;
                border: 1px solid #5f6368;
                border-radius: 4px;
                padding: 5px 7px;
                selection-background-color: #496b9a;
            }
            QComboBox QAbstractItemView {
                background-color: #292a2d;
                color: #f1f3f4;
                selection-background-color: #345b89;
                selection-color: #ffffff;
                border: 1px solid #5f6368;
            }
            QPushButton {
                background-color: #34363a;
                color: #f1f3f4;
                border: 1px solid #5f6368;
                border-radius: 4px;
                padding: 6px 12px;
            }
            QPushButton:hover {
                background-color: #414449;
                border-color: #7b8088;
            }
            QPushButton:pressed {
                background-color: #292a2d;
            }
            QPushButton:disabled {
                color: #85888d;
                background-color: #292a2d;
                border-color: #414449;
            }
            QCheckBox::indicator {
                width: 15px;
                height: 15px;
            }
            QProgressBar {
                background-color: #292a2d;
                color: #f1f3f4;
                border: 1px solid #5f6368;
                border-radius: 4px;
                text-align: center;
            }
            QProgressBar::chunk {
                background-color: #477db8;
                border-radius: 3px;
            }
            QScrollBar:vertical {
                background: #202124;
                width: 12px;
                margin: 0;
            }
            QScrollBar::handle:vertical {
                background: #5f6368;
                min-height: 24px;
                border-radius: 5px;
            }
            QScrollBar:horizontal {
                background: #202124;
                height: 12px;
                margin: 0;
            }
            QScrollBar::handle:horizontal {
                background: #5f6368;
                min-width: 24px;
                border-radius: 5px;
            }
            QScrollBar::add-line, QScrollBar::sub-line {
                width: 0;
                height: 0;
            }
            QToolButton#themeToggle {
                background: transparent;
                color: #f4d06f;
                border: none;
                border-radius: 16px;
                padding: 0;
                font-size: 20px;
            }
            QToolButton#themeToggle:hover {
                background-color: #383a3f;
            }
        """

    return """
        QWidget {
            background-color: #f4f4f4;
            color: #171717;
        }
        QMainWindow, QDialog {
            background-color: #f4f4f4;
        }
        QGroupBox {
            border: 1px solid #d2d2d2;
            border-radius: 6px;
            margin-top: 10px;
            padding: 10px 8px 8px 8px;
            font-weight: 600;
        }
        QGroupBox::title {
            subcontrol-origin: margin;
            left: 10px;
            padding: 0 5px;
            color: #333333;
        }
        QLineEdit, QComboBox, QPlainTextEdit {
            background-color: #ffffff;
            color: #171717;
            border: 1px solid #c7c7c7;
            border-radius: 4px;
            padding: 5px 7px;
            selection-background-color: #b7d4f2;
        }
        QComboBox QAbstractItemView {
            background-color: #ffffff;
            color: #171717;
            selection-background-color: #dceafa;
            selection-color: #171717;
            border: 1px solid #c7c7c7;
        }
        QPushButton {
            background-color: #f7f7f7;
            color: #171717;
            border: 1px solid #c5c5c5;
            border-radius: 4px;
            padding: 6px 12px;
        }
        QPushButton:hover {
            background-color: #e9e9e9;
            border-color: #a9a9a9;
        }
        QPushButton:pressed {
            background-color: #dddddd;
        }
        QPushButton:disabled {
            color: #999999;
            background-color: #eeeeee;
            border-color: #dddddd;
        }
        QCheckBox::indicator {
            width: 15px;
            height: 15px;
        }
        QProgressBar {
            background-color: #ffffff;
            color: #171717;
            border: 1px solid #c7c7c7;
            border-radius: 4px;
            text-align: center;
        }
        QProgressBar::chunk {
            background-color: #5794d0;
            border-radius: 3px;
        }
        QToolButton#themeToggle {
            background: transparent;
            color: #d49b13;
            border: none;
            border-radius: 16px;
            padding: 0;
            font-size: 20px;
        }
        QToolButton#themeToggle:hover {
            background-color: #e7e7e7;
        }
    """


def apply_application_theme(app: QApplication, theme: str) -> None:
    """Apply the selected theme globally, including the separate progress dialog."""
    app.setStyleSheet(application_stylesheet(theme))
    app.setProperty("enginexTheme", theme)


def windows_worker_arguments(args: list[str]) -> list[str]:
    """Translate the GUI's platform-neutral CLI args to the upstream PS1 interface."""
    translated: list[str] = []
    mapping = {
        "--drive": "-Drive",
        "--join": "-Join",
        "--engine": "-Engine",
        "--quality": "-Quality",
        "--part": "-Part",
        "--playlists": "-Playlists",
        "--list": "-List",
        "--better": "-Better",
        "--high-quality": "-HighQuality",
    }
    value_switches = {"--drive", "--join", "--engine", "--quality", "--part", "--playlists"}
    index = 0
    while index < len(args):
        item = args[index]
        option = mapping.get(item)
        if option is None:
            raise ValueError(f"Unsupported worker option: {item}")
        translated.append(option)
        if item in value_switches:
            if index + 1 >= len(args):
                raise ValueError(f"Missing value for {item}")
            translated.append(args[index + 1])
            index += 1
        index += 1
    return translated


class ProgressDialog(QDialog):
    """Non-modal live activity window. It remains available while the main UI is usable."""

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setWindowTitle("EngineX Stems — Live progress")
        self.setMinimumSize(680, 500)
        self.resize(780, 620)
        self.started_at = None

        root = QVBoxLayout(self)
        root.setContentsMargins(16, 14, 16, 14)
        root.setSpacing(9)

        title = QLabel("Current operation")
        font = title.font()
        font.setPointSize(font.pointSize() + 3)
        font.setBold(True)
        title.setFont(font)
        root.addWidget(title)

        self.stage_label = QLabel("Waiting for a job…")
        stage_font = self.stage_label.font()
        stage_font.setBold(True)
        self.stage_label.setFont(stage_font)
        self.stage_label.setWordWrap(True)
        root.addWidget(self.stage_label)

        self.detail_label = QLabel("Detailed worker activity will appear here.")
        self.detail_label.setWordWrap(True)
        root.addWidget(self.detail_label)

        self.track_label = QLabel("Current track: —")
        self.track_label.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.track_label.setWordWrap(True)
        root.addWidget(self.track_label)

        row = QHBoxLayout()
        self.track_progress = QProgressBar()
        self.track_progress.setRange(0, 100)
        self.track_progress.setValue(0)
        self.track_progress.setFormat("Current track: %p%")
        self.elapsed_label = QLabel("Elapsed: 00:00:00")
        self.elapsed_label.setAlignment(Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter)
        row.addWidget(self.track_progress, 1)
        row.addWidget(self.elapsed_label)
        root.addLayout(row)

        self.log = QPlainTextEdit()
        self.log.setReadOnly(True)
        self.log.setLineWrapMode(QPlainTextEdit.LineWrapMode.WidgetWidth)
        self.log.setPlaceholderText("Worker startup, model loading, decoding, separation, encoding and file-writing events will appear here.")
        root.addWidget(self.log, 1)

        footer = QHBoxLayout()
        self.note_label = QLabel("The window can stay open while the job runs.")
        self.note_label.setWordWrap(True)
        self.hide_button = QPushButton("Hide window")
        self.hide_button.clicked.connect(self.hide)
        footer.addWidget(self.note_label, 1)
        footer.addWidget(self.hide_button)
        root.addLayout(footer)

        self.timer = QTimer(self)
        self.timer.setInterval(1000)
        self.timer.timeout.connect(self.update_elapsed)

    def begin(self, message: str):
        self.started_at = time.monotonic()
        self.log.clear()
        self.stage_label.setText(message)
        self.detail_label.setText("Starting the EngineX worker and checking its processing environment.")
        self.track_label.setText("Current track: waiting for track selection…")
        self.track_progress.setRange(0, 0)
        self.note_label.setText("The worker may use substantial CPU while HTDemucs processes audio, especially when using CPU inference.")
        self.timer.start()

    def set_activity(self, stage: str, detail: str):
        if stage:
            self.stage_label.setText(stage)
        if detail:
            self.detail_label.setText(detail)

    def set_track(self, title: str, percent=None):
        self.track_label.setText("Current track: " + (title or "—"))
        if percent is None:
            self.track_progress.setRange(0, 0)
        else:
            self.track_progress.setRange(0, 100)
            self.track_progress.setValue(max(0, min(100, int(percent))))

    def add_log(self, line: str):
        append_plain_text_following_tail(self.log, line)

    def update_elapsed(self):
        if self.started_at is None:
            return
        seconds = max(0, int(time.monotonic() - self.started_at))
        hours, remainder = divmod(seconds, 3600)
        minutes, seconds = divmod(remainder, 60)
        self.elapsed_label.setText(f"Elapsed: {hours:02d}:{minutes:02d}:{seconds:02d}")

    def finish(self, success: bool, message: str):
        self.timer.stop()
        self.track_progress.setRange(0, 100)
        if success:
            self.track_progress.setValue(100)
            self.set_activity("Operation completed", message)
        else:
            self.set_activity("Operation stopped", message)
        self.note_label.setText("This window can be closed. The detailed log remains in the main application until it is cleared by the next job.")


class MainWindow(QMainWindow):
    def __init__(self, theme="light"):
        super().__init__()
        self.settings = QSettings()
        self.current_theme = theme if theme in ("light", "dark") else "light"
        self.setWindowTitle("EngineX Stems")
        self.setMinimumSize(780, 680)
        self.resize(940, 850)
        self.setWindowIcon(QIcon(str(APP_DIR / "icons" / ("enginex-stems.ico" if IS_WINDOWS and (APP_DIR / "icons" / "enginex-stems.ico").is_file() else "enginex-stems.svg"))))
        self.worker_script = GUI_WORKER if IS_WINDOWS and GUI_WORKER.is_file() else WORKER
        self.progress_dialog = ProgressDialog(self)
        self.progress_dialog.hide()
        self.current_activity_stage = "Ready"
        self.last_worker_output_at = time.monotonic()
        self.last_device_description = ""
        self.cpu_inference = False
        self.last_idle_notice_at = 0.0

        self.activity_timer = QTimer(self)
        self.activity_timer.setInterval(1000)
        self.activity_timer.timeout.connect(self.update_idle_activity)
        self.activity_timer.start()

        self.process = QProcess(self)
        self.process.setWorkingDirectory(str(APP_DIR))
        self.process.setProcessChannelMode(QProcess.ProcessChannelMode.MergedChannels)
        self.process.readyReadStandardOutput.connect(self.read_output)
        self.process.finished.connect(self.process_finished)
        self.process.errorOccurred.connect(self.process_error)

        self.total_files = 0
        self.current_index = 0
        self.current_track_active = False
        self.cancel_requested = False
        self.refresh_target_after_cancel = ""
        self.is_playlist_refresh = False
        self.is_playlist_listing = False

        central = QWidget()
        self.setCentralWidget(central)
        root = QVBoxLayout(central)
        root.setContentsMargins(18, 16, 18, 16)
        root.setSpacing(8)

        # Keep the title, job settings and action buttons together in the upper
        # section. The main vertical layout automatically gives the log area the
        # flexible space left over when the window is resized.
        top_panel = QWidget()
        top_layout = QVBoxLayout(top_panel)
        top_layout.setContentsMargins(0, 0, 0, 0)
        top_layout.setSpacing(12)

        header_row = QHBoxLayout()
        header_row.setContentsMargins(0, 0, 0, 0)
        header = QLabel("EngineX Stems")
        header_font = header.font()
        header_font.setPointSize(header_font.pointSize() + 7)
        header_font.setBold(True)
        header.setFont(header_font)
        header_row.addWidget(header)
        header_row.addStretch(1)

        self.theme_button = QToolButton()
        self.theme_button.setObjectName("themeToggle")
        self.theme_button.setAutoRaise(True)
        self.theme_button.setFixedSize(34, 34)
        self.theme_button.setCursor(Qt.CursorShape.PointingHandCursor)
        self.theme_button.setFont(QFont("Segoe UI Symbol", 19))
        self.theme_button.clicked.connect(self.toggle_theme)
        header_row.addWidget(self.theme_button, 0, Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignTop)
        top_layout.addLayout(header_row)
        self.update_theme_button()

        settings = QGroupBox("Job settings")
        grid = QGridLayout(settings)
        grid.setHorizontalSpacing(12)
        grid.setVerticalSpacing(9)
        grid.setColumnStretch(1, 1)

        self.action = QComboBox()
        self.action.addItems(["Generate Stems", "List / analyze only", "Copy Stems from another drive"])
        self.action.currentIndexChanged.connect(self.update_mode)
        self.target = QLineEdit()
        self.target.setPlaceholderText("Select the folder containing your Engine DJ library")
        self.source = QLineEdit()
        self.source.setPlaceholderText("Select source drive for copying Stems")
        self.engine = QComboBox()
        self.engine.addItems(["Auto", "PyTorch"])
        self.quality = QComboBox()
        self.quality.addItems(["Standard", "High"])
        self.quality.currentIndexChanged.connect(self.update_mode)
        self.playlists = QLineEdit()
        self.playlists.setPlaceholderText("Blank = all playlists; e.g. 12,15")
        self.part = QComboBox()
        self.part.addItems([
            "Entire library (1/1)", "First half (1/2)", "First third (1/3)",
            "Second half (2/2)", "Second third (2/3)", "Final third (3/3)"
        ])
        self.better = QCheckBox("Also create High Stems for tracks that already have Stems")

        self.add_row(grid, 0, "Action", self.action)
        self.add_row(grid, 1, "Target Engine Library", self.path_widget(self.target, "Select target Engine Library"))
        self.add_row(grid, 2, "Source drive (Copy only)", self.path_widget(self.source, "Select source drive"))
        self.add_row(grid, 3, "Processing engine", self.engine)
        self.add_row(grid, 4, "Stems quality", self.quality)
        self.add_row(grid, 5, "Playlist IDs", self.playlists)
        self.add_row(grid, 6, "Processing part", self.part)
        grid.addWidget(self.better, 7, 1)
        top_layout.addWidget(settings)

        action_row = QHBoxLayout()
        self.start_button = QPushButton("Generate Stems")
        self.start_button.clicked.connect(self.start_selected)
        self.list_button = QPushButton("List playlists")
        self.list_button.clicked.connect(self.list_playlists)
        self.cancel_button = QPushButton("Cancel")
        self.cancel_button.setIcon(QIcon.fromTheme("process-stop"))
        self.cancel_button.setEnabled(False)
        self.cancel_button.clicked.connect(self.cancel_worker)
        self.details_button = QPushButton("Show detailed progress")
        self.details_button.setEnabled(False)
        self.details_button.clicked.connect(self.show_progress_dialog)
        self.status = QLabel("Ready")
        self.status.setAlignment(Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter)
        action_row.addWidget(self.start_button)
        action_row.addWidget(self.list_button)
        action_row.addWidget(self.cancel_button)
        action_row.addWidget(self.details_button)
        action_row.addStretch(1)
        action_row.addWidget(self.status)
        top_layout.addLayout(action_row)

        log_group = QGroupBox("Progress and messages")
        log_layout = QVBoxLayout(log_group)
        self.log = QPlainTextEdit()
        self.log.setReadOnly(True)
        self.log.setLineWrapMode(QPlainTextEdit.LineWrapMode.NoWrap)
        self.log.setMinimumHeight(90)
        log_layout.addWidget(self.log)
        log_group.setMinimumHeight(132)

        progress_group = QGroupBox("Rendering progress")
        progress_layout = QVBoxLayout(progress_group)
        self.file_label = QLabel("Waiting for track…")
        self.file_label.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.file_label.setWordWrap(True)
        self.overall_label = QLabel("Overall: waiting for track count…")
        self.overall_bar = QProgressBar()
        self.overall_bar.setRange(0, 100)
        self.overall_bar.setValue(0)
        progress_layout.addWidget(self.file_label)
        progress_layout.addSpacing(3)
        progress_layout.addWidget(self.overall_label)
        progress_layout.addWidget(self.overall_bar)
        progress_group.setMinimumHeight(105)

        # Automatic vertical sizing: keep the job controls and rendering summary
        # at their natural heights, and let Progress and messages absorb the
        # remaining space as the user resizes the application window.
        top_panel.setMinimumHeight(0)
        log_group.setMinimumHeight(132)
        progress_group.setMinimumHeight(105)
        root.addWidget(top_panel, 0)
        root.addWidget(log_group, 1)
        root.addWidget(progress_group, 0)

        # Discard a saved splitter layout from earlier GUI revisions. The normal
        # layout now manages all section sizing automatically.
        self.settings.remove("layout/mainSplitterState")

        self.update_mode()
        self.append_log("Choose an action and select the drive containing your Engine DJ library.")
        if not IS_WINDOWS:
            self.append_log("Using your desktop's native Qt style and window decorations.")

    def update_theme_button(self):
        # The glyph shows the active theme: sun for light, moon for dark.
        if self.current_theme == "dark":
            self.theme_button.setText("☾")
            self.theme_button.setToolTip("Dark mode is active — switch to light mode")
            self.theme_button.setAccessibleName("Switch to light mode")
        else:
            self.theme_button.setText("☀")
            self.theme_button.setToolTip("Light mode is active — switch to dark mode")
            self.theme_button.setAccessibleName("Switch to dark mode")

    def toggle_theme(self):
        self.current_theme = "dark" if self.current_theme == "light" else "light"
        apply_application_theme(QApplication.instance(), self.current_theme)
        self.settings.setValue("appearance/theme", self.current_theme)
        self.settings.sync()
        self.update_theme_button()

    @staticmethod
    def add_row(grid, row, label, widget):
        grid.addWidget(QLabel(label), row, 0)
        grid.addWidget(widget, row, 1)

    def path_widget(self, edit, title):
        holder = QWidget()
        row = QHBoxLayout(holder)
        row.setContentsMargins(0, 0, 0, 0)
        row.addWidget(edit, 1)
        browse = QPushButton("Browse…")
        browse.clicked.connect(lambda: self.browse(edit, title))
        row.addWidget(browse)
        return holder

    def browse(self, edit, title):
        folder = QFileDialog.getExistingDirectory(self, title, edit.text() or str(Path.home()))
        if folder:
            edit.setText(folder)

    def update_mode(self):
        action = self.action.currentIndex()
        generating = action == 0
        joining = action == 2
        for widget in (self.engine, self.quality, self.playlists, self.part):
            widget.setEnabled(generating)
        self.better.setEnabled(generating and self.quality.currentIndex() == 1)
        self.source.setEnabled(joining)
        self.start_button.setText("Copy Stems" if joining else "Analyze" if action == 1 else "Generate Stems")
        self.list_button.setEnabled(not joining)

    def validate_paths(self, kind):
        if not self.worker_script.is_file():
            worker_name = "run-home-worker.ps1" if IS_WINDOWS else "run-home-worker.sh"
            QMessageBox.critical(self, "Missing file", f"Could not find:\n{self.worker_script}\n\nPut this GUI beside {worker_name}.")
            return False
        if IS_WINDOWS and not POWERSHELL:
            QMessageBox.critical(self, "PowerShell not found", "Windows PowerShell 5.1 could not be found. Repair Windows PowerShell and try again.")
            return False
        if not DRIVE_SCRIPT.is_file():
            QMessageBox.critical(self, "Missing file", f"Could not find:\n{DRIVE_SCRIPT}")
            return False
        target = Path(self.target.text().strip()).expanduser()
        if not self.target.text().strip() or not target.is_dir():
            QMessageBox.warning(self, "Target required", "Choose an existing target folder containing the Engine DJ library.")
            return False
        if kind == "join":
            source = Path(self.source.text().strip()).expanduser()
            if not self.source.text().strip() or not source.is_dir():
                QMessageBox.warning(self, "Source required", "Choose an existing source drive folder.")
                return False
            if target.resolve() == source.resolve():
                QMessageBox.warning(self, "Invalid drives", "Source and target folders must be different.")
                return False
        return True

    def list_playlists(self):
        if self.validate_paths("list"):
            self.run_worker(["--drive", str(Path(self.target.text()).expanduser()), "--list"], "Reading playlists…")

    def start_selected(self):
        action = self.action.currentIndex()
        kind = ("generate", "list", "join")[action]
        if not self.validate_paths(kind):
            return
        target = str(Path(self.target.text()).expanduser())

        if kind == "list":
            args = ["--drive", target, "--list"]
            message = "Analyzing library…"
        elif kind == "join":
            source = str(Path(self.source.text()).expanduser())
            answer = QMessageBox.question(
                self, "Confirm Stems copy",
                f"Target:\n{target}\n\nSource:\n{source}\n\nCopy missing Stems to the target?"
            )
            if answer != QMessageBox.StandardButton.Yes:
                return
            args = ["--drive", target, "--join", source]
            message = "Copying Stems…"
        else:
            engine = {"Auto": "auto", "PyTorch": "torch"}[self.engine.currentText()]
            quality = self.quality.currentText().lower()
            parts = ["1/1", "1/2", "1/3", "2/2", "2/3", "3/3"]
            args = ["--drive", target, "--engine", engine, "--quality", quality,
                    "--part", parts[self.part.currentIndex()]]
            if quality == "high":
                args.append("--high-quality")
                if self.better.isChecked():
                    args.append("--better")
            ids = self.playlists.text().strip()
            if ids:
                if not re.fullmatch(r"\d+(?:[,;\s]+\d+)*", ids):
                    QMessageBox.warning(self, "Invalid playlist IDs", "Use numeric IDs separated by commas, semicolons or spaces.")
                    return
                args += ["--playlists", ",".join(re.split(r"[,;\s]+", ids))]
            summary = (
                f"Target: {target}\nEngine: {engine}\nQuality: {quality}\n"
                f"Better existing Stems: {self.better.isChecked() if quality == 'high' else False}\n"
                f"Playlists: {ids or 'ALL'}\nPart: {parts[self.part.currentIndex()]}"
            )
            if QMessageBox.question(self, "Confirm Stems job", summary + "\n\nStart processing?") != QMessageBox.StandardButton.Yes:
                return
            message = "Starting Stems generation…"
        self.run_worker(args, message)

    def reset_progress(self):
        self.total_files = 0
        self.current_index = 0
        self.current_track_active = False
        self.file_label.setText("Waiting for track…")
        self.overall_label.setText("Overall: waiting for track count…")
        self.overall_bar.setRange(0, 100)
        self.overall_bar.setValue(0)

    def run_worker(self, args, message):
        if self.process.state() != QProcess.ProcessState.NotRunning:
            QMessageBox.information(self, "Busy", "A job is already running.")
            return
        self.reset_progress()
        self.progress_dialog.begin(message)
        # Keep the detailed activity window hidden until the user opens it.
        # Worker events continue updating its log and progress in the background.
        self.details_button.setEnabled(True)
        self.last_worker_output_at = time.monotonic()
        self.last_idle_notice_at = 0.0
        self.append_log("")
        self.append_log("=" * 64)
        self.append_log(message)
        self.cancel_requested = False
        self.is_playlist_listing = "--list" in args
        self.set_busy(True, message)
        if IS_WINDOWS:
            try:
                worker_args = windows_worker_arguments(args)
            except ValueError as exc:
                self.set_busy(False, "Error")
                QMessageBox.critical(self, "Invalid job options", str(exc))
                return
            command_args = ["-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(self.worker_script), *worker_args]
            self.append_log("Command: " + subprocess.list2cmdline([POWERSHELL, *command_args]))

            # Windows commonly runs without Developer Mode, so Hugging Face
            # falls back to ordinary file copies instead of symlinks. That is
            # supported; suppress only the informational cache warning. Apply
            # this to the PowerShell worker process so Python and its children
            # inherit it without requiring Administrator rights or system-wide
            # environment changes.
            worker_environment = QProcessEnvironment.systemEnvironment()
            worker_environment.insert("HF_HUB_DISABLE_SYMLINKS_WARNING", "1")
            if PROGRESS_WORKER.is_file():
                worker_environment.insert("ENGINEX_GUI_DRIVE_SCRIPT", str(PROGRESS_WORKER))
            self.process.setProcessEnvironment(worker_environment)
            self.process.start(POWERSHELL, command_args)
        else:
            self.append_log("Command: bash run-home-worker.sh " + " ".join(shlex.quote(arg) for arg in args))
            # Run the worker in its own process group. This lets Cancel stop the
            # shell, Python worker, and any model-rendering child processes together.
            self.process.start("setsid", ["--wait", "bash", str(WORKER), *args])

    def cancel_worker(self):
        if self.process.state() == QProcess.ProcessState.NotRunning:
            return
        answer = QMessageBox.question(
            self,
            "Cancel Stems operation",
            "Stop the current operation now? The track currently being rendered may need to be started again.",
            QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No,
            QMessageBox.StandardButton.No,
        )
        if answer != QMessageBox.StandardButton.Yes:
            return

        self.cancel_requested = True
        self.refresh_target_after_cancel = str(Path(self.target.text()).expanduser())
        self.cancel_button.setEnabled(False)
        self.status.setText("Cancelling…")
        self.append_log("\\nCancel requested. Stopping the worker and its child processes…")
        self.stop_worker_tree(force=False)
        # If a child ignores the first stop request, force-stop the full tree.
        QTimer.singleShot(4000, self.force_stop_worker)

    def force_stop_worker(self):
        if not self.cancel_requested or self.process.state() == QProcess.ProcessState.NotRunning:
            return
        self.stop_worker_tree(force=True)

    def stop_worker_tree(self, force: bool):
        if self.process.state() == QProcess.ProcessState.NotRunning:
            return
        if IS_WINDOWS:
            # taskkill /T includes powershell.exe, its Python child and any
            # model-rendering descendants; stopping only the PS host can orphan them.
            try:
                subprocess.run(
                    ["taskkill.exe", "/PID", str(int(self.process.processId())), "/T", "/F"],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    check=False,
                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
                )
            except (OSError, ValueError):
                self.process.kill() if force else self.process.terminate()
        else:
            try:
                os.killpg(int(self.process.processId()), 9 if force else 15)
            except (ProcessLookupError, PermissionError, ValueError):
                self.process.kill() if force else self.process.terminate()

    def read_output(self):
        data = bytes(self.process.readAllStandardOutput()).decode("utf-8", errors="replace")
        for line in data.splitlines():
            self.handle_worker_line(line)

    def show_progress_dialog(self):
        self.progress_dialog.show()
        self.progress_dialog.raise_()
        self.progress_dialog.activateWindow()

    def update_idle_activity(self):
        if self.process.state() == QProcess.ProcessState.NotRunning:
            return
        idle = time.monotonic() - self.last_worker_output_at
        if idle < 8 or time.monotonic() - self.last_idle_notice_at < 12:
            return
        if self.current_activity_stage in ("decode", "separation", "model"):
            if self.cpu_inference:
                note = ("No new chunk has completed yet. The worker is reading/decoding the current track and running HTDemucs inference on the CPU; "
                        "high CPU use is expected. The next detailed update appears when another audio window finishes.")
            else:
                note = ("No new worker message has arrived yet. Audio decoding, model loading or neural inference can take time on large tracks. "
                        "The worker remains active; the next update appears when the current stage reports progress.")
            self.progress_dialog.set_activity(self.progress_dialog.stage_label.text(), note)
            self.last_idle_notice_at = time.monotonic()

    def update_activity_event(self, event):
        name = event.get("event", "stage")
        stage = event.get("stage", "working")
        message = event.get("message", "EngineX worker is running.")
        self.current_activity_stage = stage
        self.last_worker_output_at = time.monotonic()
        self.last_idle_notice_at = 0.0

        stage_names = {
            "startup": "Starting EngineX worker",
            "library": "Scanning Engine DJ library",
            "planning": "Checking existing Stems and preparing track list",
            "model": "Preparing HTDemucs AI model",
            "decode": "Reading and decoding current audio track",
            "separation": "Separating audio with HTDemucs",
            "finalising": "Finalising separated audio",
            "saving": "Saving Stems to the library",
            "complete": "Track saved successfully",
            "error": "Processing error",
        }
        title = stage_names.get(stage, stage.replace("_", " ").capitalize())
        self.progress_dialog.set_activity(title, message)

        device = str(event.get("device", ""))
        if name == "model_ready" and device:
            self.last_device_description = device
            self.cpu_inference = device.lower().startswith("cpu")
        if name == "track_start":
            index = int(event.get("index") or 0)
            total = int(event.get("total") or self.total_files or 0)
            title_text = str(event.get("title") or "Unknown track")
            if total:
                self.total_files = max(self.total_files, total)
                self.current_index = index
                self.overall_bar.setRange(0, self.total_files)
                self.overall_bar.setValue(max(0, index - 1))
                done = max(0, index - 1)
                percent = int(done * 100 / self.total_files) if self.total_files else 0
                self.overall_label.setText(f"Overall: {done}/{self.total_files} files completed ({percent}%)")
            self.current_track_active = True
            self.file_label.setText(title_text)
            self.progress_dialog.set_track(title_text, 0)
        elif name == "track_progress":
            title_text = str(event.get("title") or self.file_label.text())
            self.file_label.setText(title_text)
            self.progress_dialog.set_track(title_text, event.get("percent"))
        elif name == "track_rendered" or name == "saving":
            title_text = str(event.get("title") or self.file_label.text())
            self.file_label.setText(title_text)
            if name == "track_rendered":
                self.progress_dialog.set_track(title_text, 100)
        elif name == "track_finished":
            index = int(event.get("index") or self.current_index)
            total = int(event.get("total") or self.total_files)
            if total:
                self.total_files = max(self.total_files, total)
                done = min(index, self.total_files)
                self.overall_bar.setRange(0, self.total_files)
                self.overall_bar.setValue(done)
                percent = int(done * 100 / self.total_files)
                self.overall_label.setText(f"Overall: {done}/{self.total_files} files completed ({percent}%)")
            self.current_track_active = False
            self.file_label.setText("Saved: " + str(event.get("title") or "track"))
            self.progress_dialog.set_track(str(event.get("title") or "track"), 100)

        timestamp = event.get("time") or time.strftime("%H:%M:%S")
        log_line = f"[{timestamp}] [{stage.upper()}] {message}"
        self.append_log(log_line)

    def handle_worker_line(self, line):
        self.last_worker_output_at = time.monotonic()
        if line.startswith("ENGINEX_GUI_ACTIVITY "):
            try:
                event = json.loads(line[len("ENGINEX_GUI_ACTIVITY "):])
                self.update_activity_event(event)
            except (ValueError, TypeError) as exc:
                self.append_log("[Activity message could not be parsed] " + str(exc))
                self.append_log(line)
            return

        lower = line.lower()
        if "this is the first start: the stems model" in lower:
            self.current_activity_stage = "model"
            self.progress_dialog.set_activity("Preparing AI dependencies", line)
        elif "htdemucs engine:" in lower:
            self.current_activity_stage = "model"
            self.progress_dialog.set_activity("HTDemucs backend prepared", line)
        elif line.startswith("Quality:"):
            self.current_activity_stage = "model"
            self.progress_dialog.set_activity("Preparing HTDemucs model", "The drive worker is loading the selected model before processing the first track.")
        elif "without stems" in lower and "quality:" not in lower:
            self.current_activity_stage = "planning"
            self.progress_dialog.set_activity("Preparing track list", line)

        match = re.search(r"\[(\d+)\s+of\s+(\d+)\]\s*(.*)", line)
        if match:
            index, total = int(match.group(1)), int(match.group(2))
            description = match.group(3).strip()
            self.total_files = max(self.total_files, total)
            self.current_index = index
            # The stock worker prints this summary after a track has finished.
            done = max(0, min(index, self.total_files))
            self.file_label.setText("Last completed: " + (description or "track"))
            self.overall_bar.setRange(0, self.total_files)
            self.overall_bar.setValue(done)
            percent = int(done * 100 / self.total_files) if self.total_files else 0
            self.overall_label.setText(f"Overall: {done}/{self.total_files} files completed ({percent}%)")
        elif line.startswith("Ready:"):
            ready = re.search(r"Ready:\s*(\d+)\s+songs", line, re.IGNORECASE)
            if ready:
                self.total_files = max(self.total_files, int(ready.group(1)))
                self.overall_bar.setRange(0, max(1, self.total_files))
                self.overall_bar.setValue(self.total_files)
                self.overall_label.setText(f"Overall: {self.total_files}/{self.total_files} files completed (100%)")
            self.file_label.setText("All tracks rendered")
        self.append_log(line)

    def process_finished(self, exit_code, _exit_status):
        self.read_output()
        was_cancelled = self.cancel_requested
        was_playlist_refresh = self.is_playlist_refresh
        self.cancel_requested = False
        self.is_playlist_refresh = False

        if was_cancelled:
            # Clear partial render output and reset both progress bars.
            # Then refresh the playlist listing from the same target library.
            self.log.clear()
            self.reset_progress()
            self.append_log("Stems operation cancelled.")
            self.append_log("Refreshing playlists from the target drive …")
            self.set_busy(True, "Reloading playlists…")
            QTimer.singleShot(300, self.reload_playlists_after_cancel)
            return

        if was_playlist_refresh:
            if exit_code == 0:
                self.set_busy(False, "Playlists refreshed")
                self.append_log("Playlists refreshed successfully.")
            else:
                self.set_busy(False, "Playlist refresh failed")
                self.append_log(f"Playlist refresh failed (exit code {exit_code}).")
                QMessageBox.warning(
                    self, "Playlist refresh failed",
                    f"Could not refresh playlists (exit code {exit_code}). Check the log for details."
                )
            return

        if self.is_playlist_listing:
            self.is_playlist_listing = False
            if exit_code == 0:
                self.set_busy(False, "Playlists listed")
                self.append_log("Playlists listed successfully.")
            else:
                self.set_busy(False, "Playlist listing failed")
                self.append_log(f"Playlist listing failed (exit code {exit_code}).")
                QMessageBox.warning(
                    self, "Playlist listing failed",
                    f"Could not list playlists (exit code {exit_code}). Check the log for details."
                )
            return

        if exit_code == 0 and self.total_files:
            self.overall_bar.setRange(0, self.total_files)
            self.overall_bar.setValue(self.total_files)
            self.overall_label.setText(f"Overall: {self.total_files}/{self.total_files} files completed (100%)")
            self.file_label.setText("Finished")
        else:
            self.file_label.setText("Stopped")
        self.set_busy(False, "Completed" if exit_code == 0 else f"Finished with errors (exit code {exit_code})")
        self.append_log("\nFinished")
        if exit_code != 0:
            QMessageBox.warning(self, "Worker finished", f"The task returned exit code {exit_code}. Check the log for details.")

    def reload_playlists_after_cancel(self):
        target_text = self.refresh_target_after_cancel
        self.refresh_target_after_cancel = ""
        target = Path(target_text).expanduser() if target_text else None
        if target is None or not target.is_dir():
            self.set_busy(False, "Cancelled")
            self.append_log("Could not refresh playlists: the target library folder is unavailable.")
            return
        self.is_playlist_refresh = True
        self.run_worker(
            ["--drive", str(target), "--list"],
            "Reloading playlists…"
        )

    def process_error(self, _error):
        if self.process.state() == QProcess.ProcessState.NotRunning:
            self.set_busy(False, "Error")
            self.append_log("Could not start the worker process.")

    def set_busy(self, busy, text):
        self.start_button.setEnabled(not busy)
        self.list_button.setEnabled(not busy and self.action.currentIndex() != 2)
        self.cancel_button.setEnabled(busy)
        self.details_button.setEnabled(busy or self.progress_dialog.log.blockCount() > 0)
        self.status.setText(text)
        if not busy and self.progress_dialog.started_at is not None:
            self.progress_dialog.finish(text == "Completed" or text == "Playlists listed" or text == "Playlists refreshed", text)

    def append_log(self, text):
        append_plain_text_following_tail(self.log, text)
        self.progress_dialog.add_log(text)


def main():
    app = QApplication(sys.argv)
    app.setApplicationName("EngineX Stems")
    app.setOrganizationName("EngineX")
    icon_file = APP_DIR / "icons" / ("enginex-stems.ico" if IS_WINDOWS and (APP_DIR / "icons" / "enginex-stems.ico").is_file() else "enginex-stems.svg")
    app.setWindowIcon(QIcon(str(icon_file)))
    settings = QSettings()
    theme = str(settings.value("appearance/theme", "light")).strip().lower()
    if theme not in ("light", "dark"):
        theme = "light"
    apply_application_theme(app, theme)
    window = MainWindow(theme=theme)
    window.show()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
