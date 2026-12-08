import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import secrets_scan as scan  # noqa: E402


class LineRulesTest(unittest.TestCase):
    """What a single added line must and must not trigger."""

    def hits(self, text, path="lib/features/subscriptions/x.dart"):
        return [f.rule for f in scan.scan_line(path, text)]

    def test_vless_share_link_is_a_finding(self):
        line = (
            "vless://f2976bce-047a-49a4-91ec-8f18d603475d@92.223.84.84:443"
            "?security=reality&sni=storage.yandex.net#%F0%9F%87%AD%F0%9F%87%BA"
        )
        self.assertIn("vpn-share-link", self.hits(line))

    def test_vmess_and_hysteria_share_links_are_findings(self):
        for scheme in ("vmess", "trojan", "ss", "hysteria2", "hy2", "tuic"):
            with self.subTest(scheme=scheme):
                self.assertIn(
                    "vpn-share-link",
                    self.hits(f"{scheme}://abcdef0123456789@example.org:8443?x=1"),
                )

    def test_bare_scheme_constant_is_not_a_finding(self):
        self.assertEqual(self.hits("static const _vless = 'vless://';"), [])

    def test_reality_public_key_is_a_finding(self):
        line = '    "publicKey": "7zd9mJilgjOrg_ohtw23Vmio-pdnYqeP_r-kiWt87Cg",'
        self.assertIn("reality-key", self.hits(line))

    def test_reality_public_key_in_a_code_comment_is_not_a_finding(self):
        self.assertEqual(
            self.hits("// settings['publicKey'] holds the REALITY key"), []
        )

    def test_socks_login_pair_is_a_finding(self):
        line = '{"user": "vpnliberty", "pass": "890fcf3bd1"}'
        self.assertIn("socks-login", self.hits(line))

    def test_wireguard_private_key_is_a_finding(self):
        line = "PrivateKey = " + "aBcD1eFg2hIj3kLm4nOp5qRs6tUv7wXy8zAb9cD0eF="
        self.assertIn("wireguard-key", self.hits(line))

    def test_known_token_formats_are_findings(self):
        # Assembled from parts on purpose. A literal that looks like a real
        # token is refused by GitHub push protection before it ever reaches the
        # branch, and the scanner would flag this file too: the test must not
        # contain the thing it is testing for.
        cases = {
            "github-token": "ghp" + "_A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8",
            "aws-access-key": "AKIA" + "IOSFODNN7EXAMPLE",
            "google-api-key": "AIza" + "SyA1234567890abcdefghijklmnopqrstu",
            "slack-token": "xoxb" + "-123456789012-abcdefghijklmnop",
            "openai-key": "sk-proj-" + "a" * 40,
            "jwt": "eyJhbGciOiJIUzI1NiJ9" + ".eyJzdWIiOiIxMjM0NTY3ODkwIn0"
                   + ".abcdefghijklmn",
        }
        for rule, token in cases.items():
            with self.subTest(rule=rule):
                self.assertIn(rule, self.hits(f'const t = "{token}";'))

    def test_private_key_block_is_a_finding(self):
        self.assertIn(
            "private-key", self.hits("-----BEGIN OPENSSH PRIVATE KEY" + "-----")
        )

    def test_url_with_credentials_is_a_finding(self):
        self.assertIn(
            "url-credentials", self.hits("https://robot:s3cr3tPass@build.example.org/")
        )

    def test_dart_identifier_is_not_a_finding(self):
        self.assertEqual(self.hits("final password = target.salamanderPassword;"), [])

    def test_interpolated_value_is_not_a_finding(self):
        self.assertEqual(self.hits("apiKey: '${env.apiKey}',"), [])

    def test_placeholder_is_not_a_finding(self):
        self.assertEqual(self.hits('"apiKey": "<your-api-key>"'), [])

    def test_short_password_is_not_a_finding(self):
        self.assertEqual(self.hits("password: 'hunter2',"), [])

    def test_random_looking_password_is_a_finding(self):
        self.assertIn("generic-secret", self.hits('password: "Xq7vB2mLp9RzT4wK",'))

    def test_fixture_passwords_in_tests_are_not_a_finding(self):
        self.assertEqual(
            self.hits('const password = "Xq7vB2mLp9RzT4wK";', path="test/a_test.dart"),
            [],
        )

    def test_config_shapes_in_tests_are_not_findings(self):
        cases = (
            "final link = 'ss://aes-256-gcm:p%40ss@example.com:8388#Plain';",
            "const u = 'vless://f2976bce-047a-49a4-91ec-8f18d603475d@1.2.3.4:443';",
            'const json = \'{"publicKey": "7zd9mJilgjOrg_ohtw23Vmio-pdnYqeP_r-kiWt87Cg"}\';',
        )
        for line in cases:
            with self.subTest(line=line):
                self.assertEqual(self.hits(line, path="test/a_test.dart"), [])

    def test_inline_allow_marker_suppresses_the_line(self):
        line = 'vless://f2976bce-047a-49a4-91ec-8f18d603475d@1.2.3.4:443'
        self.assertEqual(self.hits(line), ["vpn-share-link"])
        self.assertEqual(self.hits(line + "  // secrets-scan: allow"), [])

    def test_evidence_is_masked(self):
        findings = scan.scan_line("lib/x.dart", "token = 'ghp_" + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8'")
        self.assertTrue(findings)
        self.assertNotIn("A1b2C3d4E5f6G7h8", findings[0].evidence)


class PathRulesTest(unittest.TestCase):
    def test_subscription_dump_names_are_findings(self):
        for path in (
            "tmp_sub.json",
            "subscription.json",
            "cfg/prod_sub_backup.json",
            ".env",
            ".env.local",
            "ios/keys/dev.p12",
            "android/key.properties",
            "wg0.conf",
            "client.ovpn",
            "signing/App.mobileprovision",
        ):
            with self.subTest(path=path):
                self.assertTrue(scan.scan_path(path), f"{path} should be flagged")

    def test_ordinary_sources_are_not_findings(self):
        for path in (
            "lib/features/vpn/data/obfuscation_gate.dart",
            "test/features/geo/fixtures/provider_config.json",
            "pubspec.lock",
            "README.md",
        ):
            with self.subTest(path=path):
                self.assertEqual(scan.scan_path(path), [])


class DiffParsingTest(unittest.TestCase):
    # Assembled from parts: a contiguous token in this file is refused by
    # GitHub push protection (see above).
    TOKEN = "AIza" + "SyA1234567890abcdefghijklmnopqrstu"

    DIFF = (
        "diff --git a/lib/a.dart b/lib/a.dart\n"
        "--- a/lib/a.dart\n"
        "+++ b/lib/a.dart\n"
        "@@ -1,2 +1,3 @@\n"
        " context\n"
        f"+const key = '{TOKEN}';\n"
        " context\n"
        "diff --git a/bin/x b/bin/x\n"
        "--- a/bin/x\n"
        "+++ /dev/null\n"
    )

    def test_added_lines_carry_file_and_line_number(self):
        lines = list(scan.added_lines(self.DIFF))
        self.assertEqual(len(lines), 1)
        path, number, text = lines[0]
        self.assertEqual(path, "lib/a.dart")
        self.assertEqual(number, 2)
        self.assertIn("AIza", text)


class CliTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.repo = Path(self.tmp.name)
        self.git("init", "-q")
        self.git("config", "user.email", "t@example.org")
        self.git("config", "user.name", "t")

    def git(self, *args):
        return subprocess.run(
            ["git", *args], cwd=self.repo, capture_output=True, text=True, check=True
        )

    def stage(self, name, content):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
        self.git("add", name)

    def run_scan(self, *args):
        old = os.getcwd()
        os.chdir(self.repo)
        try:
            return scan.main(list(args))
        finally:
            os.chdir(old)

    def test_staged_subscription_dump_fails_the_commit(self):
        self.stage("tmp_sub.json", '{"outbounds": []}')
        self.assertEqual(self.run_scan("--staged"), 1)

    def test_staged_clean_change_passes(self):
        self.stage("lib/app.dart", "void main() {}\n")
        self.assertEqual(self.run_scan("--staged"), 0)

    def test_staged_share_link_fails_the_commit(self):
        self.stage(
            "lib/app.dart",
            "const s = 'vless://f2976bce-047a-49a4-91ec-8f18d603475d@1.2.3.4:443';\n",
        )
        self.assertEqual(self.run_scan("--staged"), 1)


if __name__ == "__main__":
    unittest.main()
