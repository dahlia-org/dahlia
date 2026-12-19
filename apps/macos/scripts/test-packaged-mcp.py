#!/usr/bin/env python3
"""Smoke-test a signed MCP helper's relocated resources against an anonymous, read-only fixture."""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: test-packaged-mcp.py <development-profile.app>")
    app = Path(sys.argv[1]).resolve()
    root = Path(__file__).resolve().parents[3]
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    source = app / "Contents"
    definitions = source / "Resources/Dahlia_DahliaFoundation.bundle/AgentDefinitions"
    catalog = json.loads((definitions / "catalog.json").read_text())
    assert "account-analyst" in catalog and len(catalog) == len(set(catalog)), catalog
    for entry in catalog:
        folder = definitions / entry
        manifest = json.loads((folder / "dahlia-agent.json").read_text())
        assert manifest["id"] == entry and manifest["schemaVersion"] == 1, manifest
        assert (folder / "SOUL.md").is_file(), folder
        for skill_name in manifest["skills"]:
            assert (folder / "skills" / skill_name / "SKILL.md").is_file(), skill_name
    with tempfile.TemporaryDirectory(prefix="dahlia-packaged-mcp-") as temporary:
        directory = Path(temporary)
        profile = directory / "Profile"
        profile.mkdir()
        database = profile / "dahlia.sqlite"
        shutil.copy2(root / "apps/macos/Tests/DahliaTests/Fixtures/Architecture/v74/dahlia.sqlite", database)
        digest = hashlib.sha256(database.read_bytes()).digest()
        contents = directory / "Dahlia.app/Contents"
        (contents / "Helpers").mkdir(parents=True)
        helper = contents / "Helpers/dahlia-mcp"
        shutil.copy2(source / "Helpers/dahlia-mcp", helper)
        for name in ["Dahlia_Dahlia.bundle", "Dahlia_DahliaFoundation.bundle"]:
            shutil.copytree(source / "Resources" / name, contents / "Resources" / name)
        with (contents / "Info.plist").open("wb") as stream:
            plistlib.dump({"DAHLIA_DEVELOPMENT_DIRECTORY": str(profile)}, stream)

        # This marker exists only in the relocated copy, so the build-tree fallback cannot satisfy the check.
        name = "packaged-resource-check"
        skill = contents / "Resources/Dahlia_DahliaFoundation.bundle/Skills" / name
        skill.mkdir()
        marker = f"---\nname: {name}\ndescription: Relocated resource smoke test\n---\nPackaged resources resolved.\n"
        (skill / "SKILL.md").write_text(marker)
        uri = f"skill://dahlia/{name}/SKILL.md"
        requests = [
            {"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                                                        "clientInfo": {"name": name, "version": "1"}}},
            {"method": "notifications/initialized"},
            {"id": 2, "method": "tools/call", "params": {"name": "list_workspaces", "arguments": {}}},
            {"id": 3, "method": "resources/list"},
            {"id": 4, "method": "resources/read", "params": {"uri": uri}},
        ]
        payload = "".join(json.dumps({"jsonrpc": "2.0", **request}) + "\n" for request in requests)
        result = subprocess.run(
            [str(helper), "--account", "local"], input=payload, capture_output=True, text=True, timeout=30,
            env={**os.environ, "DAHLIA_RUNTIME_PROFILE": "development"},
        )
        if result.returncode:
            raise AssertionError(f"packaged helper exited {result.returncode}: {result.stderr}")
        replies = {reply["id"]: reply for line in result.stdout.splitlines() if (reply := json.loads(line)).get("id")}
        assert set(replies) == {1, 2, 3, 4}, replies
        for reply in replies.values():
            assert "error" not in reply, reply
        workspaces = replies[2]["result"]
        assert not workspaces.get("isError", False), workspaces
        assert workspaces["structuredContent"]["workspaces"], workspaces
        assert any(resource["uri"] == uri for resource in replies[3]["result"]["resources"])
        assert not any("/account-analysis/" in resource["uri"] for resource in replies[3]["result"]["resources"])
        assert replies[4]["result"]["contents"][0]["text"] == marker
        assert hashlib.sha256(database.read_bytes()).digest() == digest, "read-only helper modified the fixture"
    print("Packaged MCP: signature, Agent definitions, scoped skills, Workspace read, relocated resources, and unchanged fixture passed")


if __name__ == "__main__":
    main()
