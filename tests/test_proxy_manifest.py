import pathlib, subprocess, tempfile, unittest

CHECK = pathlib.Path(__file__).resolve().parents[1] / 'shell/check-mzwrt-manifest.sh'
BASE = ['luci-app-store', 'quickstart', 'luci-app-quickstart', 'luci-app-partexp', 'luci-theme-argon']

class ProxyManifestTests(unittest.TestCase):
    def run_check(self, packages, name='other-router'):
        with tempfile.TemporaryDirectory() as d:
            pathlib.Path(d, 'immortalwrt-' + name + '.manifest').write_text(''.join(p + ' - 1\n' for p in packages))
            return subprocess.run(['sh', str(CHECK), d, 'lite', 'no', '25', 'arm64'], capture_output=True, text=True)

    def test_other_device_with_both_plugins_is_accepted(self):
        result = self.run_check(BASE + ['luci-app-passwall', 'luci-app-openclash'])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_missing_either_plugin_fails(self):
        for packages in (BASE, BASE + ['luci-app-passwall'], BASE + ['luci-app-openclash']):
            with self.subTest(packages=packages):
                self.assertNotEqual(self.run_check(packages).returncode, 0)

    def test_passwall2_not_substituted(self):
        self.assertNotEqual(self.run_check(BASE + ['luci-app-passwall2', 'luci-app-openclash']).returncode, 0)

if __name__ == '__main__': unittest.main()
