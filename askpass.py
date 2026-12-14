#!/usr/bin/env python3
"""Askpass helper that draws `sudo -A` prompts with the Całestia polkit card.

sudo runs this program as the unprivileged user and reads the password from its
stdout. The program forwards the prompt to the running shell plugin over a Unix
socket in XDG_RUNTIME_DIR and waits for the card to return the password, so sudo
and polkit authentication look the same.

When the shell (or this plugin) is not running, the prompt falls back to kdialog
or zenity: losing the styled dialog must not make privilege escalation impossible.

    SUDO_ASKPASS=/path/to/askpass.py sudo -A ...

Only the session user can reach the socket: it lives in XDG_RUNTIME_DIR, which is
a private directory, so the password is exposed no further than sudo's own stdout.
"""

from __future__ import annotations

import json
import os
import shutil
import socket
import subprocess
import sys

SOCKET_NAME = "caelestia-polkit-agent-askpass.sock"
CONNECT_TIMEOUT_SECONDS = 2.0
ANSWER_TIMEOUT_SECONDS = 300.0
FALLBACK_TITLE = "sudo"


def socket_path() -> str | None:
    """The path the plugin listens on; the environment override exists for tests."""
    override = os.environ.get("CAELESTIA_POLKIT_ASKPASS_SOCKET")
    if override:
        return override
    runtime = os.environ.get("XDG_RUNTIME_DIR")
    return os.path.join(runtime, SOCKET_NAME) if runtime else None


def read_line(conn: socket.socket) -> bytes | None:
    """Read one newline-terminated line; None means the peer closed the connection."""
    buffer = b""
    while b"\n" not in buffer:
        chunk = conn.recv(4096)
        if not chunk:
            return None
        buffer += chunk
    return buffer.split(b"\n", 1)[0]


def ask_plugin(prompt: str) -> tuple[str, str]:
    """Ask the shell card for the password.

    Returns (state, password) where state is "answer", "cancelled", "timeout" or
    "unavailable". Only "unavailable" may fall back to another dialog: a timeout
    means the card is up but the question went unanswered.
    """
    path = socket_path()
    if not path or not os.path.exists(path):
        return "unavailable", ""

    try:
        conn = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        conn.settimeout(CONNECT_TIMEOUT_SECONDS)
        conn.connect(path)
    except OSError:
        return "unavailable", ""

    try:
        # The parent is sudo: the card uses its pid to tell a retry (wrong password,
        # same sudo process) from a fresh command invocation.
        request = json.dumps({"prompt": prompt, "pid": os.getppid()}, ensure_ascii=False) + "\n"
        try:
            conn.sendall(request.encode("utf-8"))
        except OSError:
            return "unavailable", ""

        conn.settimeout(ANSWER_TIMEOUT_SECONDS)
        try:
            line = read_line(conn)
        except socket.timeout:
            return "timeout", ""
        except OSError:
            return "unavailable", ""
        if line is None:
            # The card closed without answering: the shell went away under it.
            return "unavailable", ""

        try:
            reply = json.loads(line.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            return "unavailable", ""
        if reply.get("cancelled"):
            return "cancelled", ""
        password = reply.get("password")
        if isinstance(password, str):
            return "answer", password
        return "unavailable", ""
    finally:
        conn.close()


def fallback(prompt: str) -> str | None:
    """A plain dialog for when the shell is not there to draw the card."""
    if shutil.which("kdialog"):
        return run_dialog(["kdialog", "--password", prompt, "--title", FALLBACK_TITLE])
    if shutil.which("zenity"):
        return run_dialog(["zenity", "--password", f"--title={FALLBACK_TITLE}", f"--text={prompt}"])
    return None


def run_dialog(argv: list[str]) -> str | None:
    try:
        result = subprocess.run(argv, capture_output=True, check=False)
    except OSError:
        return None
    if result.returncode != 0:
        return None
    return result.stdout.decode("utf-8", "replace").rstrip("\n")


def main() -> int:
    prompt = " ".join(sys.argv[1:]).strip() or "[sudo] password:"
    state, password = ask_plugin(prompt)

    if state == "answer":
        sys.stdout.write(password + "\n")
        return 0
    if state != "unavailable":
        # The user cancelled in the card, or never answered: sudo must fail closed.
        return 1

    password = fallback(prompt)
    if password is None:
        return 1
    sys.stdout.write(password + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
