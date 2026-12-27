"""Check source archive metadata, package inputs and shipped UI without an NDK."""
from pathlib import Path
import re
import os
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import build
from scripts import setup_cargo_config as setup


class SourceBuild(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.template = self.base / 'template'
        self.template.mkdir()
        for name in ('customize.sh', 'module.prop'):
            shutil.copy(ROOT/'template'/name, self.template/name)

    def test_archive_identity(self):
        with patch.object(build, 'REPO_ROOT', self.base):
            self.assertEqual(build.build_identity(), ('330', 'source'))
        self.assertEqual(build.get_version_from_cargo_toml(), '1.5.3')

    def test_android_config_points_at_local_bindings(self):
        ndk = self.base / 'ndk'
        tools = ndk / 'toolchains/llvm/prebuilt/linux-x86_64/bin'
        tools.mkdir(parents=True)
        for arch in ('aarch64', 'x86_64'):
            for suffix in ('clang', 'clang++'):
                (tools/f'{arch}-linux-android26-{suffix}').touch()
        (tools/'llvm-ar').touch()
        output = self.base / 'Boring SSL/build'
        bindings = output.parent/'rust/bssl-sys'
        output.mkdir(parents=True)
        with patch.dict(os.environ, BORINGSSL_BUILD_DIR=str(output)):
            with self.assertRaises(FileNotFoundError):
                setup.render_config(ndk, 'linux-x86_64', 26)
            bindings.mkdir(parents=True)
            (bindings/'Cargo.toml').touch()
            config = build.toml.loads(setup.render_config(ndk, 'linux-x86_64', 26))
        self.assertEqual(config['env']['BORINGSSL_BUILD_DIR'], output.as_posix())
        self.assertEqual(config['patch']['crates-io']['bssl-sys']['path'], bindings.as_posix())
        for arch in ('aarch64', 'x86_64'):
            linker = config['target'][arch+'-linux-android']['linker']
            self.assertIn(arch+'-linux-android26-clang', linker)

    def test_identity_replacement(self):
        build.modify_module_prop(self.template, '2.0.1', '456', 'abcde00', False)
        props = (self.template/'module.prop').read_text().splitlines()
        self.assertIn('version=2.0.1 (456-abcde00-debug)', props)
        self.assertIn('versionCode=456', props)
        for invalid in ('', 'version=one\nversion=two'):
            with self.assertRaises(ValueError):
                build.replace_setting(invalid, 'version', 'test')

    def test_arch_and_sdk(self):
        for abi, arch in build.ABI_TO_MODULE_ARCHES.items():
            build.configure_template_for_abi(self.template, abi)
            lines = (self.template/'customize.sh').read_text().splitlines()
            self.assertIn(f'SUPPORTED_ABIS="{arch}"', lines)
            self.assertIn('MIN_SDK=31', lines)

    def test_missing_installer_rejected_before_packaging(self):
        with patch.object(build, 'REPO_ROOT', self.base):
            with self.assertRaisesRegex(FileNotFoundError, 'update-binary'):
                build.validate_template()

    def test_packaged_ui_complete(self):
        template = ROOT/'template'
        files = {f.relative_to(template).as_posix() for f in (template/'webroot').rglob('*')
                 if f.is_file() and not f.name.endswith('.sha256')}
        self.assertEqual(sorted(files), (template/'webroot.manifest').read_text().splitlines())
        html = (template/'webroot/index.html').read_text()
        refs = re.findall(r'(?:href|src)="\./([^"]+)"', html)
        self.assertTrue(any('boot-guard-' in ref for ref in refs))
        for ref in refs:
            self.assertIn('webroot/'+ref, files)


if __name__ == '__main__':
    unittest.main()
