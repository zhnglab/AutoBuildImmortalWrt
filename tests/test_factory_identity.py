#!/usr/bin/env python3
import os, re, subprocess, tempfile, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
SCRIPT=ROOT/'files/etc/uci-defaults/99-zz-mzwrt-brand'

class IdentityTest(unittest.TestCase):
    def run_case(self, ssid, preserved=False):
        with tempfile.TemporaryDirectory() as d:
            b=Path(d)
            for p in ['etc/config','lib/wifi','usr/lib','bin','tmp']:(b/p).mkdir(parents=True,exist_ok=True)
            (b/'etc/config/argon').write_text('config global\n')
            (b/'etc/openwrt_release').write_text("DISTRIB_RELEASE='25.12.2'\n")
            (b/'etc/shadow').write_text('root:oldhash:1:0:99999:7:::\n')
            template='set ${si}.ssid=\'${defaults?.ssid || "ImmortalWrt"}\'\n'
            (b/'lib/wifi/mac80211.uc').write_text(template)
            if preserved:(b/'sysupgrade.tgz').touch()
            uci=b/'bin/uci'
            uci.write_text('#!/bin/sh\nprintf "%s\\n" "$*" >> "$MZ_TEST_LOG"\ncase "$*" in "-q show wireless") [ "$MZ_SSID" = existing ] && echo "wireless.default_radio0=wifi-iface" ;; "-q get wireless.default_radio0.mode") echo ap ;; esac\nexit 0\n')
            uci.chmod(0o755)
            sed=b/'bin/sed'
            sed.write_text("#!/bin/sh\nif [ \"$1\" = -i ]; then shift; exec /usr/bin/sed -i.mzwrt-test-backup \"$@\"; fi\nexec /usr/bin/sed \"$@\"\n")
            sed.chmod(0o755)
            script=SCRIPT.read_text()
            script=re.sub(r'(?<![\w./-])(/(?:etc/|tmp/|usr/lib/|lib/wifi/|sysupgrade\.tgz))',lambda m: str(b)+m[1],script)
            p=b/'test.sh';p.write_text(script);log=b/'calls'
            r=subprocess.run(['/bin/sh',str(p)],env={**os.environ,'PATH':str(b/'bin')+':/usr/bin:/bin','MZ_TEST_LOG':str(log),'MZ_SSID':ssid},capture_output=True,text=True)
            self.assertEqual(r.returncode,0,r.stderr)
            return (b/'lib/wifi/mac80211.uc').read_text(),(b/'etc/shadow').read_text(),log.read_text() if log.exists() else ''
    def test_late_wifi_defaults_use_requested_ssid(self):
        template,shadow,calls=self.run_case('none')
        self.assertIn('Mz.Wrt',template)
        self.assertNotIn('ImmortalWrt',template)
        expected=subprocess.check_output(['openssl','passwd','-1','-salt','mzwrt123','root'],text=True).strip()
        self.assertEqual(shadow.split(':')[1],expected)
    def test_existing_ap_uses_requested_ssid(self):
        _,_,calls=self.run_case('existing')
        self.assertIn('wireless.default_radio0.ssid=Mz.Wrt',calls)
    def test_clean_install_sets_argon_light(self):
        _,_,calls=self.run_case('none')
        self.assertIn('argon.@global[0].mode=light',calls)
        self.assertIn('luci.main.mediaurlbase=/luci-static/argon',calls)
    def test_kept_config_is_not_rewritten(self):
        template,shadow,calls=self.run_case('existing',preserved=True)
        self.assertIn('ImmortalWrt',template)
        self.assertIn('oldhash',shadow)
        self.assertNotIn('ssid=',calls)
if __name__=='__main__': unittest.main()
