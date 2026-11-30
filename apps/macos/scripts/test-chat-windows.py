#!/usr/bin/env python3
"""Exercise production ChatWindowView in real SwiftUI scenes with fake services."""

import os
from pathlib import Path
import subprocess
import tempfile


def main():
    root = Path(__file__).resolve().parents[3]
    env = os.environ.copy()
    xcode = Path("/Applications/Xcode.app/Contents/Developer")
    if not env.get("DEVELOPER_DIR") and xcode.is_dir():
        env["DEVELOPER_DIR"] = str(xcode)
    with tempfile.TemporaryDirectory(prefix="dahlia-chat-windows-") as temporary:
        executable = str(Path(temporary) / "ChatWindowHarness")
        subprocess.run(
            [
                "xcrun", "swiftc", "-parse-as-library", "-swift-version", "6",
                str(root / "apps/macos/Tests/WindowHarnesses/ChatWindowHarness.swift"),
                str(root / "apps/macos/Sources/Dahlia/Views/Chat/ChatWindowView.swift"),
                "-o", executable,
            ],
            env=env, check=True, timeout=120,
        )
        subprocess.run([executable], env=env, check=True, timeout=30)


if __name__ == "__main__":
    main()
