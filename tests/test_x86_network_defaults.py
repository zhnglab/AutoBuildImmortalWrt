import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
import unittest


HELPER = Path(__file__).resolve().parents[1] / 'files/lib/mzwrt/x86-network-defaults.sh'

OPENWRT_COMMANDS = """#!/usr/bin/env python3
import json
import os
from pathlib import Path
import shlex
import sys

args = sys.argv[1:]
if Path(sys.argv[0]).name == 'jsonfilter':
    value = json.loads(Path(args[args.index('-i') + 1]).read_text())
    expression = args[args.index('-e') + 1]
    for part in expression[2:].split('.') if expression != '@' else ():
        if part not in value:
            sys.exit(1)
        value = value[part]
    print(value if isinstance(value, str) else json.dumps(value))
    sys.exit()

state = Path(os.environ['TEST_UCI_STATE'])
values = json.loads(state.read_text())
if args[0] == '-q':
    args.pop(0)
command, argument = args
if command == 'get':
    if argument not in values:
        sys.exit(1)
    value = values[argument]
    print(' '.join(value) if isinstance(value, list) else value)
    sys.exit()
if command == 'show':
    for key, value in values.items():
        if key.startswith(argument + '.'):
            options = value if isinstance(value, list) else [value]
            print(key + '=' + ' '.join(shlex.quote(item) for item in options))
    sys.exit()
if argument == os.environ.get('TEST_UCI_FAIL_ON'):
    sys.exit(1)
if command == 'revert':
    original = json.loads(Path(os.environ['TEST_UCI_ORIGINAL']).read_text())
    for key in values.keys() | original.keys():
        if key == argument or key.startswith(argument + '.'):
            values.pop(key, None)
            if key in original:
                values[key] = original[key]
elif command == 'delete':
    if argument not in values:
        sys.exit(1)
    for key in [key for key in values if key == argument or key.startswith(argument + '.')]:
        del values[key]
elif command == 'set':
    key, value = argument.split('=', 1)
    values[key] = value
elif command == 'add_list':
    key, value = argument.split('=', 1)
    values.setdefault(key, []).append(value)
else:
    raise AssertionError(command)
state.write_text(json.dumps(values))
"""


def factory_config(wan):
    config = {
        'network.loopback': 'interface',
        'network.loopback.device': 'lo',
        'network.lan': 'interface',
        'network.lan.device': 'br-lan',
        'network.lan.proto': 'static',
        'network.lan.ipaddr': ['192.168.1.1/24'],
        'network.lan.ip6assign': '60',
        'network.cfg_bridge': 'device',
        'network.cfg_bridge.name': 'br-lan',
        'network.cfg_bridge.type': 'bridge',
        'network.cfg_bridge.ports': ['eth0'],
        'dhcp.lan': 'dhcp',
        'dhcp.lan.interface': 'lan',
        'dhcp.lan.ra': 'server',
        'dhcp.lan.dhcpv6': 'server',
    }
    if wan:
        config.update({
            'network.wan': 'interface',
            'network.wan.device': 'eth1',
            'network.wan.proto': 'dhcp',
            'network.wan6': 'interface',
            'network.wan6.device': 'eth1',
            'network.wan6.proto': 'dhcpv6',
        })
    return config


def run_defaults(config, ports, *, target='x86/64', explicit_board=False, dsa=False, fail_on=''):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        state = root / 'uci.json'
        state.write_text(json.dumps(config))
        original = root / 'uci-original.json'
        original.write_text(state.read_text())
        bin_dir = root / 'bin'
        bin_dir.mkdir()
        for name in ('uci', 'jsonfilter'):
            command = bin_dir / name
            command.write_text(OPENWRT_COMMANDS)
            command.chmod(0o755)

        board_script = root / 'etc/board.d/02_network'
        board_script.parent.mkdir(parents=True)
        (root / 'etc/openwrt_release').write_text(f"DISTRIB_TARGET='{target}'\n")
        board = {'model': {'id': 'firmware-bios-name'}}
        if explicit_board:
            board['network'] = {
                'lan': {'device': 'eth0', 'protocol': 'static'},
                'wan': {'device': 'eth1', 'protocol': 'dhcp'},
            }
        board_script.write_text(f"printf '%s\\n' {shlex.quote(json.dumps(board))} > \"$CFG\"\n")

        net = root / 'sys/class/net'
        net.mkdir(parents=True)
        for port in ports:
            node = net / port
            (node / 'device').mkdir(parents=True)
            (node / 'type').write_text('1\n')
        (net / 'veth123').mkdir()
        (net / 'veth123/type').write_text('1\n')
        if dsa:
            (net / 'eth0/phys_switch_id').write_text('001122334455\n')
        result = subprocess.run(
            ['sh', '-c', 'if [ -r "$1" ]; then . "$1"; mzwrt_x86_network_defaults "$2"; fi',
             'mzwrt-test', str(HELPER), str(root)],
            env={**os.environ, 'PATH': f"{bin_dir}:{os.environ['PATH']}",
                 'TEST_UCI_STATE': str(state), 'TEST_UCI_ORIGINAL': str(original),
                 'TEST_UCI_FAIL_ON': fail_on},
            check=False,
        )
        if result.returncode != bool(fail_on):
            raise AssertionError(f"unexpected helper exit status {result.returncode}")
        return json.loads(state.read_text())


class X86NetworkDefaultsTest(unittest.TestCase):
    def test_single_nic_uses_lan_as_dhcp_client_without_serving_addresses(self):
        config = run_defaults(factory_config(wan=True), ['eth0'])
        self.assertEqual(config['network.lan.proto'], 'dhcp')
        self.assertEqual(config['network.cfg_bridge.ports'], ['eth0'])
        self.assertNotIn('network.lan.ipaddr', config)
        self.assertNotIn('network.lan.ip6assign', config)
        self.assertNotIn('network.wan', config)
        self.assertNotIn('network.wan6', config)
        self.assertEqual(config['dhcp.lan.ignore'], '1')
        for option in ('ra', 'dhcpv6', 'ndp'):
            self.assertEqual(config[f'dhcp.lan.{option}'], 'disabled')

    def test_multiple_nics_use_eth0_for_wan_and_keep_static_management(self):
        config = run_defaults(factory_config(wan=True), ['eth0', 'eth1', 'eth2'])
        self.assertEqual(config.get('network.wan.device'), 'eth0')
        self.assertEqual(config.get('network.wan6.device'), 'eth0')
        self.assertEqual(config['network.cfg_bridge.ports'], ['eth1', 'eth2'])
        self.assertEqual(config['network.lan.proto'], 'static')
        self.assertEqual(config['network.lan.ipaddr'], ['192.168.1.1/24'])
        self.assertNotIn('dhcp.lan.ignore', config)

    def test_newly_available_nic_adds_missing_wan_interfaces(self):
        config = run_defaults(factory_config(wan=False), ['eth0', 'eth1'])
        self.assertEqual(config.get('network.wan.device'), 'eth0')
        self.assertEqual(config['network.wan.proto'], 'dhcp')
        self.assertEqual(config.get('network.wan6.device'), 'eth0')
        self.assertEqual(config['network.wan6.proto'], 'dhcpv6')

    def test_explicit_oem_mapping_is_untouched_even_if_it_matches_the_fallback(self):
        config = factory_config(wan=True)
        self.assertEqual(run_defaults(config, ['eth0', 'eth1'], explicit_board=True), config)

    def test_switch_and_vlan_topologies_are_untouched(self):
        config = factory_config(wan=True)
        self.assertEqual(run_defaults(config, ['eth0', 'eth1'], dsa=True), config)
        config['network.guest_vlan'] = 'bridge-vlan'
        config['network.guest_vlan.device'] = 'br-lan'
        self.assertEqual(run_defaults(config, ['eth0', 'eth1']), config)

    def test_write_failure_reverts_staged_port_changes(self):
        config = factory_config(wan=True)
        changed = run_defaults(config, ['eth0', 'eth1', 'eth2'],
                               fail_on='network.wan6.device=eth0')
        self.assertEqual(changed, config)

    def test_write_failure_reverts_staged_dhcp_changes(self):
        config = factory_config(wan=True)
        changed = run_defaults(config, ['eth0'], fail_on='dhcp.lan.ra=disabled')
        self.assertEqual(changed, config)

    def test_additional_logical_interfaces_are_untouched(self):
        config = factory_config(wan=True)
        config['network.guest'] = 'interface'
        config['network.guest.device'] = 'eth2'
        config['network.guest.proto'] = 'static'
        self.assertEqual(run_defaults(config, ['eth0', 'eth1', 'eth2']), config)

    def test_arm_and_unknown_physical_port_names_are_untouched(self):
        config = factory_config(wan=True)
        self.assertEqual(run_defaults(config, ['eth0', 'eth1'], target='rockchip/armv8'), config)
        self.assertEqual(run_defaults(config, ['eth0', 'enp1s0']), config)


if __name__ == '__main__':
    unittest.main()
