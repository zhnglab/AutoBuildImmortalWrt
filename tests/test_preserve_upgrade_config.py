#!/usr/bin/env python3
# Exercise the actual startup scripts with a scratch filesystem and recorded UCI commands.
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
STARTUP = (
    'files/etc/uci-defaults/99-custom.sh',
    'glinet/99-custom.sh',
    'files/etc/uci-defaults/99-zz-mzwrt-brand',
    'files/etc/uci-defaults/99-zzz-mzwrt-immortalwrt',
)
USER_MANAGED = ('/etc/config/pppoe-settings', '/etc/shadow', '/etc/config/firewall', '/etc/opkg/distfeeds.conf')

class KeepConfigTest(unittest.TestCase):
    def run_boot_script(self, script, marker, *, retry=False):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            for directory in ('etc/config', 'etc/opkg', 'tmp', 'bin', 'usr/lib'):
                (base / directory).mkdir(parents=True, exist_ok=True)
            (base / 'etc/openwrt_release').write_text("DISTRIB_ID='ImmortalWrt'\nDISTRIB_RELEASE='25.12.1'\nDISTRIB_DESCRIPTION='before'\n")
            fixture = {path: 'preserved-setting\n' for path in USER_MANAGED}
            fixture['/etc/config/pppoe-settings'] = 'enable_pppoe=no\n'
            fixture['/etc/shadow'] = 'root:test-only-placeholder:1:0:99999:7:::\n'
            fixture['/etc/opkg/distfeeds.conf'] = 'src/gz base https://mirrors.cernet.edu.cn/immortalwrt/releases/test/base\n'
            for path, content in fixture.items():
                (base / path.lstrip('/')).write_text(content)
            (base / marker.lstrip('/')).touch()
            stub = base/'bin/uci'
            stub.write_text('#!/bin/sh\nprintf "%s\\n" "$*" >> "$MZWRT_UCI_LOG"\ncase "$*" in "-q get network.lan.proto") echo static;; esac\nexit 0\n')
            stub.chmod(0o755)
            other = base / 'bin/chpasswd'
            other.write_text('#!/bin/sh\ncat >/dev/null\nprintf "chpasswd\\n" >> "$MZWRT_UCI_LOG"\n')
            other.chmod(0o755)
            original = (ROOT / script).read_text()
            rewritten = re.sub(r'(?<![\w./-])(/(?:etc/|tmp/|usr/lib/|usr/libexec/|usr/sbin/|www/|lib/mzwrt/|sysupgrade\.tgz))', lambda m: str(base)+m[1], original)
            path = base/'test.sh'
            path.write_text(rewritten)
            log = base/'uci.log'
            for attempt in range(2 if retry else 1):
                if attempt:
                    (base / marker.lstrip('/')).unlink()
                result = subprocess.run(['/bin/sh',path], env={**os.environ,'PATH':str(base/'bin')+':/bin:/usr/bin','MZWRT_UCI_LOG':str(log)}, capture_output=True, text=True,timeout=10)
                calls = log.read_text() if log.exists() else ''
                self.assertEqual(0, result.returncode, result.stderr)
                self.assertNotRegex(calls, r'(?m)^(?:-q )?(?:set|add|delete|commit|batch|chpasswd)(?:\s|$)')
                self.assertEqual(fixture, {p:(base/p.lstrip('/')).read_text() for p in fixture})
                if 'brand' in script or 'immortalwrt' in script:
                    self.assertIn('Mz.Wrt', (base/'etc/openwrt_release').read_text())

    def test_kept_config_is_not_rewritten(self):
        for script in STARTUP:
            for archive in ('/sysupgrade.tgz', '/tmp/sysupgrade.tar'):
                with self.subTest(script=script, archive=archive):
                    self.run_boot_script(script, archive)
    def test_metadata_retry_still_keeps_config_after_archive_cleanup(self):
        for script in STARTUP[2:]:
            with self.subTest(script=script):
                self.run_boot_script(script, '/sysupgrade.tgz', retry=True)


if __name__ == '__main__':
    unittest.main()
