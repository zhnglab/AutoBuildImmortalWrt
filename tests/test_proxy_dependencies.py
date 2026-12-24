"""Offline regression fixtures; these are not real firmware build/boot tests."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / 'shell/check-proxy-manifest.sh'
WRAPPER = ROOT / 'shell/check-mzwrt-manifest.sh'
COMMON = set('firewall4 nftables-json ip-full dnsmasq-full kmod-nft-core '
             'kmod-nft-nat kmod-nf-nat kmod-nft-tproxy kmod-nf-tproxy '
             'kmod-nf-conntrack'.split())
OC = set('luci-app-openclash bash curl ca-bundle ruby ruby-yaml unzip '
         'luci-compat kmod-tun kmod-inet-diag'.split())
PW = set('luci-app-passwall ipt2socks kmod-nft-socket kmod-nf-socket '
         'kmod-nf-reject kmod-nf-reject6'.split())
BRAND = set('luci-app-store quickstart luci-app-quickstart luci-app-partexp '
            'luci-theme-argon'.split())
DOCKER = set('docker dockerd luci-app-dockerman'.split())


class ManifestTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='manifest space ')
        self.base = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, packages, directory=None, name='firmware.manifest', series=24):
        directory = directory or self.base
        directory.mkdir(parents=True, exist_ok=True)
        version = '6.6.93-1-aabb' if series == 24 else '6.12.0-r1'
        (directory / name).write_text(''.join(f'{p} - {version}\n' for p in sorted(packages)))
        return directory

    def run_check(self, directory=None, expected='both', wrapper=None):
        args = [str(directory or self.base), expected]
        script = HELPER
        if wrapper:
            script = WRAPPER
            args = [str(directory or self.base), *wrapper]
        return subprocess.run(['sh', str(script), *args], text=True, capture_output=True)

    def assert_result(self, result, success, contains=None):
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        if contains:
            self.assertIn(contains, result.stdout + result.stderr)

    def test_version_architecture_matrix(self):
        for series in (24, 25):
            for target in ('x86/64', 'rockchip/armv8', 'armsr/armv8', 'sunxi/cortexa53'):
                with self.subTest(series=series, target=target):
                    d = self.write(COMMON | OC | PW | BRAND | DOCKER |
                                   ({'luci-app-turboacc'} if series == 24 else set()),
                                   self.base / str(series) / target, series=series)
                    self.assert_result(self.run_check(d, wrapper=['full', 'yes', str(series)]), True)

    def test_every_required_dependency_missing(self):
        for p in COMMON | OC | PW:
            with self.subTest(missing=p):
                self.write((COMMON | OC | PW) - {p})
                self.assert_result(self.run_check(), False, p if p != 'nftables-json' else 'provider')

    def test_multiple_missing_dependencies_reported(self):
        self.write((COMMON | OC | PW) - {'kmod-nft-tproxy', 'kmod-nf-tproxy', 'kmod-nft-socket'})
        r = self.run_check()
        for p in ('kmod-nft-tproxy', 'kmod-nf-tproxy', 'kmod-nft-socket'):
            self.assert_result(r, False, p)

    def test_nftables_provider_variants(self):
        for provider in ('nftables-json', 'nftables-nojson', 'nftables'):
            with self.subTest(provider=provider):
                self.write((COMMON | OC | PW) - {'nftables-json'} | {provider})
                self.assert_result(self.run_check(), True)

    def test_wrong_iptables_backend_does_not_satisfy_nft(self):
        self.write((COMMON | OC | PW) - {'kmod-nft-tproxy'} |
                   {'kmod-ipt-tproxy', 'iptables-mod-tproxy'})
        self.assert_result(self.run_check(), False, 'kmod-nft-tproxy')

    def test_prefix_collision_does_not_pass(self):
        self.write((COMMON | OC | PW) - {'kmod-nft-tproxy'} | {'kmod-nft-tproxy-extra'})
        self.assert_result(self.run_check(), False, 'kmod-nft-tproxy')

    def test_openclash_alone_does_not_require_passwall_socket(self):
        self.write(COMMON | OC)
        self.assert_result(self.run_check(expected='auto'), True)
        self.assert_result(self.run_check(), False, 'luci-app-passwall')

    def test_passwall_alone(self):
        self.write(COMMON | PW)
        self.assert_result(self.run_check(expected='auto'), True)

    def test_lite_without_proxy(self):
        self.write(BRAND)
        self.assert_result(self.run_check(wrapper=['lite', 'no', '25']), True)

    def test_lite_mt7621_preserves_quickstart_exception(self):
        self.write({'luci-app-store'})
        self.assert_result(self.run_check(wrapper=['lite', 'no', '24', 'mt7621']), True)

    def test_lite_cannot_include_openclash(self):
        self.write(BRAND | OC | COMMON)
        self.assert_result(self.run_check(wrapper=['lite', 'no', '25']), False, 'luci-app-openclash')

    def test_no_manifest_empty_directory(self):
        self.assert_result(self.run_check(), False, 'No installed-package manifest')

    def test_empty_manifest_cannot_meet_both(self):
        self.write(set())
        self.assert_result(self.run_check(), False, 'luci-app-openclash')

    def test_package_cache_is_not_installed_evidence(self):
        (self.base / 'kmod-nft-tproxy_1_aarch64.ipk').touch()
        (self.base / 'kmod-nft-tproxy-1.apk').touch()
        self.write((COMMON | OC | PW) - {'kmod-nft-tproxy'})
        self.assert_result(self.run_check(), False, 'kmod-nft-tproxy')

    def test_multi_manifest_all_pass(self):
        for n in ('a.manifest', 'b.manifest'):
            self.write(COMMON | OC | PW | BRAND, name=n, series=25)
        self.assert_result(self.run_check(wrapper=['full', 'no', '25']), True)

    def test_multi_manifest_bad_second_fails(self):
        self.write(COMMON | OC | PW, name='a.manifest')
        self.write((COMMON | OC | PW) - {'kmod-nft-tproxy'}, name='b.manifest')
        self.assert_result(self.run_check(), False, 'b.manifest')

    def test_no_union_across_manifest_files(self):
        self.write((COMMON | OC | PW) - {'kmod-nft-tproxy'}, name='a.manifest')
        self.write({'kmod-nft-tproxy'}, name='b.manifest')
        self.assert_result(self.run_check(), False, 'a.manifest')

    def test_crlf_and_extra_whitespace(self):
        (self.base / 'firmware.manifest').write_bytes(''.join(
            f'  {p}\t-\t1\r\n' for p in COMMON | OC | PW).encode())
        self.assert_result(self.run_check(), True)

    def test_existing_brand_docker_series_policies(self):
        pkgs = COMMON | OC | PW | BRAND
        self.write(pkgs)
        self.assert_result(self.run_check(wrapper=['full', 'yes', '25']), False, 'docker')
        self.assert_result(self.run_check(wrapper=['full', 'no', '24']), False, 'luci-app-turboacc')
        self.write(pkgs | DOCKER)
        self.assert_result(self.run_check(wrapper=['full', 'no', '25']), False, 'docker')
        self.write(pkgs | {'luci-app-passwall2'})
        self.assert_result(self.run_check(wrapper=['full', 'no', '25']), False, 'luci-app-passwall2')

    def test_invalid_policy_parameters(self):
        self.assert_result(self.run_check(expected='unknown'), False, 'Invalid')
        for args in (['weird', 'no', '24'], ['full', 'true', '24'], ['full', 'no', '23']):
            self.assert_result(self.run_check(wrapper=args), False, 'Invalid')

    def test_checker_independent_of_current_directory(self):
        self.write(COMMON | OC | PW | BRAND)
        r = subprocess.run(['sh', str(WRAPPER), str(self.base), 'full', 'no', '25'],
                           cwd='/', text=True, capture_output=True)
        self.assert_result(r, True)


    def test_workflow_gates_before_firmware_delivery(self):
        for name in ('build-QEMU-arm64-24.10.x.yml', 'build-sunxi-cortexa53-24.10.x.yml',
                     'build-sunxi-cortexa53-25.12.x.yml', 'build-RaspBerryPi-24.10.x.yml',
                     'build-rockchip-immortalWrt-24.10.x.yml', 'build-rockchip-25.12.x.yml',
                     'build-wireless-router.yml', 'build-wireless-router25.12.yml'):
            with self.subTest(workflow=name):
                s = (ROOT / '.github/workflows' / name).read_text()
                gate = s.index('check-proxy-manifest.sh') if 'check-proxy-manifest.sh' in s else s.index('check-mzwrt-manifest.sh')
                self.assertLess(gate, s.index('uses: softprops/action-gh-release'))

    def test_readonly_diagnostic_calls(self):
        # Execute with spies for router-specific tools. Reject all changing actions.
        bindir = self.base / 'bin'
        bindir.mkdir()
        log = self.base / 'calls'
        spy = bindir / 'spy'
        spy.write_text('#!/bin/sh\nprintf "%s:%s\\n" "${0##*/}" "$*" >> "$SPY_LOG"\n'
                       'case "${0##*/}:$*" in\n'
                       'opkg:--version|opkg:list-installed|apk:--version|apk:info|'
                       'nft:--version|dnsmasq:--version|ubus:"call system board"|'
                       'jsonfilter:*|uci:"-q get openclash.config."*) exit 0;;\n'
                       '*) echo "unexpected command" >&2; exit 99;; esac\n')
        spy.chmod(0o755)
        for name in ('opkg', 'apk', 'uci', 'ubus', 'jsonfilter', 'dnsmasq', 'nft',
                     'modprobe', 'insmod', 'rmmod', 'fw4', 'ip', 'reboot', 'wget', 'curl'):
            (bindir / name).symlink_to(spy)
        env = dict(os.environ, PATH=f'{bindir}:/usr/bin:/bin', SPY_LOG=str(log))
        r = subprocess.run(['sh', str(ROOT / 'shell/diagnose-openclash-readonly.sh')],
                           capture_output=True, text=True, env=env)
        self.assert_result(r, True, 'Read-only collection complete')
        calls = log.read_text()
        self.assertNotIn('unexpected command', r.stderr)
        for forbidden in ('modprobe:', 'insmod:', 'rmmod:', 'fw4:', 'ip:', 'reboot:', 'wget:', 'curl:'):
            self.assertNotIn(forbidden, calls)
        self.assertIn('opkg:list-installed', calls)
        self.assertIn('apk:info', calls)
        self.assertIn('nft:--version', calls)


    def test_dependency_selection_leaves_lite_apps_unchanged(self):
        selector = ROOT / 'shell/select-proxy-packages.sh'
        for selected in ('luci-app-store luci-app-upnp', 'luci-app-openclash-extra', '-luci-app-openclash'):
            with self.subTest(selected=selected):
                r = subprocess.run(['sh', str(selector), selected], text=True, capture_output=True, check=True)
                self.assertEqual(r.stdout.strip(), selected)

    def test_selected_proxy_packages_satisfy_the_manifest_gate(self):
        selector = ROOT / 'shell/select-proxy-packages.sh'
        for selected in ('luci-app-openclash', 'luci-app-passwall', 'luci-app-openclash luci-app-passwall'):
            with self.subTest(selected=selected):
                r = subprocess.run(['sh', str(selector), selected], text=True, capture_output=True, check=True)
                self.write(set(r.stdout.split()))
                self.assert_result(self.run_check(expected='auto'), True)

    def test_dependency_selection_precedes_imagebuilder(self):
        checked = 0
        for p in ROOT.rglob('build*.sh'):
            s = p.read_text()
            if '\nmake image ' in s:
                self.assertLess(s.index('sh shell/select-proxy-packages.sh'), s.index('\nmake image '), str(p))
                checked += 1
        self.assertGreaterEqual(checked, 8)


if __name__ == '__main__':
    unittest.main()
