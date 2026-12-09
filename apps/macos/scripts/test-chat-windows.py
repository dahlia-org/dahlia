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
        source = root / "apps/macos/Sources/DahliaUI/Features/Chat/ChatWindowView.swift"
        isolated = Path(temporary) / source.name
        # The harness supplies the surrounding domain models and preferences; keep the production view body intact.
        isolated.write_text(source.read_text().replace("import DahliaDomain\n", "", 1))
        subprocess.run(
            [
                "xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-package-name", "DahliaWindowHarness",
                str(root / "apps/macos/Tests/WindowHarnesses/ChatWindowHarness.swift"),
                str(isolated),
                "-o", executable,
            ],
            env=env, check=True, timeout=120,
        )
        subprocess.run([executable], env=env, check=True, timeout=30)


if __name__ == "__main__":
    main()
