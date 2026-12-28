#!/usr/bin/env python3
"""Regressions for generation when a later CUE export fails."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class GenerationTests(unittest.TestCase):
    def test_failed_export_never_replaces_the_previous_workflows(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            scripts = root / "scripts"
            scripts.mkdir()
            shutil.copy2(Path(__file__).with_name("gen-ci.sh"), scripts)
            workflows = root / ".github" / "workflows"
            workflows.mkdir(parents=True)
            header = "# Generated from ci/*.cue by scripts/gen-ci.sh. Do not edit.\n"
            originals = {"first.yml": header + "old: first\n", "second.yml": header + "old: second\n",
                         "stale.yml": header + "old: stale\n", "manual.yml": "manual: true\n"}
            for name, contents in originals.items():
                (workflows / name).write_text(contents)
            bin_dir = root / "bin"
            bin_dir.mkdir()
            mise = bin_dir / "mise"
            mise.write_text('''#!/bin/sh
case "$*" in
  *"-e names "*) printf 'first\\nsecond\\n' ;;
  *"-e workflows.first "*) printf 'new: first\\n' ;;
  *"-e workflows.second "*) [ "${FAIL_EXPORT:-}" != 1 ] || exit 7; printf 'new: second\\n' ;;
  *) exit 2 ;;
esac
''')
            mise.chmod(0o755)
            env = {**os.environ, "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}"}
            def snapshot():
                return {p.name: p.read_text() for p in workflows.glob("*.yml")}
            def generate(**extra):
                return subprocess.run(["bash", str(scripts / "gen-ci.sh")], env={**env, **extra}, capture_output=True, check=False)
            self.assertNotEqual(generate(FAIL_EXPORT="1").returncode, 0)
            self.assertEqual(snapshot(), originals)
            self.assertEqual(generate().returncode, 0)
            self.assertEqual(snapshot(), {"first.yml": header + "new: first\n", "second.yml": header + "new: second\n",
                                          "manual.yml": "manual: true\n"})


if __name__ == "__main__":
    unittest.main()
