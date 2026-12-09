"""Read-only WSL eligibility checks against isolated Linux account fixtures."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest
import sandbox  # noqa: F401

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(Path('/usr/bin/zsh').exists(), 'needs the supported Zsh path')
class WslProbeTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.data = self.home / 'custom-data'
        self.bin = self.home / 'bin'
        self.bin.mkdir()
        (self.data / 'ssc').mkdir(parents=True)
        (self.home / '.ssc-brew.zsh').write_text('# fixture\n')
        (self.home / '.zshrc').write_text('_ssc_data="fixture"\n')
        (self.data / 'ssc/state.json').write_text(json.dumps({'.zshrc': {'sha256': 'a' * 64}}))
        self.uid(1000)
        source = (ROOT / 'config/powershell/profile.ps1').read_text()
        self.command = re.search(r"\$check = @'\n(.*?)\n'@", source, re.S)[1]
        # Only the OS identity and default UID are fixtures; execute the exact
        # shipped validation without WSL, package installation or real HOME.
        self.command = self.command.replace('. /etc/os-release', 'ID=ubuntu')
        self.env = dict(os.environ, HOME=str(self.home), XDG_DATA_HOME=str(self.data),
                        PATH=f'{self.bin}{os.pathsep}{os.environ["PATH"]}')

    def uid(self, value):
        file = self.bin / 'id'
        file.write_text(f'#!/bin/sh\nprintf "%s\\n" {value}\n')
        file.chmod(0o755)

    def eligible(self):
        return subprocess.run(['sh', '-c', self.command], env=self.env,
                              capture_output=True, timeout=5).returncode == 0

    def test_existing_ssc_with_custom_xdg_path_is_eligible(self):
        self.assertTrue(self.eligible())

    def test_plain_zsh_missing_or_malformed_state_is_ineligible(self):
        file = self.data / 'ssc/state.json'
        for content in ('{}', 'null', 'not json', '{".zshrc": {"sha256": "bad"}}'):
            with self.subTest(content=content):
                file.write_text(content)
                self.assertFalse(self.eligible())
        file.unlink()
        self.assertFalse(self.eligible())

    def test_root_and_unsupported_distribution_are_ineligible(self):
        self.uid(0)
        self.assertFalse(self.eligible())
        self.uid(1000)
        self.command = self.command.replace('ID=ubuntu', 'ID=unsupported')
        self.assertFalse(self.eligible())

    def test_missing_managed_configuration_is_ineligible(self):
        (self.home / '.zshrc').write_text('# plain user zsh\n')
        self.assertFalse(self.eligible())
        (self.home / '.zshrc').write_text('_ssc_data="fixture"\n')
        (self.home / '.ssc-brew.zsh').unlink()
        self.assertFalse(self.eligible())
