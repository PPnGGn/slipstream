#!/usr/bin/env python3
"""Keep subscription dumps and credentials out of this repository.

Why this exists: a downloaded subscription (`tmp_sub.json`, 57 working client
configs with live server addresses, user UUIDs, REALITY keys and SOCKS logins)
was committed to a public repository and shipped inside every release source
archive. Deleting the file later did not remove it from the history, the tags or
the archives. This scanner is the guard that runs before that can happen again:

    python3 tool/secrets_scan.py --staged     # pre-commit hook, added lines
    python3 tool/secrets_scan.py --tree       # every tracked file as it is now
    python3 tool/secrets_scan.py --range A B  # added lines between revisions
    python3 tool/secrets_scan.py --history    # every added line ever, all refs

Exit codes: 0 nothing found, 1 findings, 2 bad usage. Values in the report are
masked: the scanner never prints a secret in full.

Two kinds of findings: file names that only ever hold secrets or client configs
(`tmp_*.json`, `.env`, `key.properties`, `*.ovpn`), and lines that look like a
working config or a credential. A deliberate fixture is kept by marking its
line `secrets-scan: allow`. Tests are skipped for the "this is a config" rules,
because fixtures have to contain configs; token formats, private keys and file
names are checked everywhere.
"""

from __future__ import annotations

import argparse
import math
import re
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

ALLOW_MARKER = "secrets-scan: allow"

# --- what a line can be -----------------------------------------------------
#
# `skip_tests` rules describe the shape of a client config. Test fixtures need
# those, so they are not reported there; the token/credential rules still are.


@dataclass(frozen=True)
class Rule:
    id: str
    pattern: re.Pattern
    why: str
    skip_tests: bool = False


RULES = (
    Rule("private-key", re.compile(r"-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----"),
         "a private key"),
    Rule("aws-access-key", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"),
         "an AWS access key id"),
    Rule("github-token",
         re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{50,})"),
         "a GitHub token"),
    Rule("openai-key", re.compile(r"\bsk-(?:ant-|proj-)?[A-Za-z0-9_-]{32,}"),
         "an OpenAI/Anthropic key"),
    Rule("google-api-key", re.compile(r"\bAIza[0-9A-Za-z_-]{30,}"),
         "a Google API key"),
    Rule("slack-token", re.compile(r"\bxox[abposr]-[A-Za-z0-9-]{20,}"),
         "a Slack token"),
    Rule("stripe-key", re.compile(r"\b[rs]k_live_[A-Za-z0-9]{20,}"),
         "a Stripe secret key"),
    Rule("sendgrid-key", re.compile(r"\bSG\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}"),
         "a SendGrid key"),
    Rule("telegram-bot-token", re.compile(r"\b\d{8,10}:AA[A-Za-z0-9_-]{30,}"),
         "a Telegram bot token"),
    Rule("jwt", re.compile(r"\beyJ[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{10,}"),
         "a JWT"),
    Rule("wireguard-key",
         re.compile(r"(?i)\b(?:private|preshared)key\s*=\s*[A-Za-z0-9+/]{42,44}={0,2}"),
         "a WireGuard key"),
    # The shape of the leak: share links and client configs are working servers.
    Rule("vpn-share-link",
         re.compile(r"\b(?:vless|vmess|trojan|ss|hysteria2?|hy2|tuic)://"
                    r"[A-Za-z0-9@:%.+~#=_-]{12,}"),
         "a VPN share link (a working server config)", skip_tests=True),
    Rule("reality-key", re.compile(r'"publicKey"\s*:\s*"[A-Za-z0-9_-]{40,44}"'),
         "a REALITY public key of a real server", skip_tests=True),
    Rule("socks-login",
         re.compile(r'"user"\s*:\s*"[^"]{2,}"\s*,\s*"pass(?:word)?"\s*:\s*"[^"]{4,}"'),
         "a login and password pair of a proxy", skip_tests=True),
    Rule("url-credentials",
         re.compile(r"\b[a-z][a-z0-9+.-]*://[^/\s:@]{1,64}:[^/\s@]{6,}@"),
         "credentials inside a URL", skip_tests=True),
)

# A secret-looking assignment. Reported only when the value also looks random:
# an identifier, an interpolation or a placeholder is not a secret.
GENERIC_SECRET = re.compile(
    r"(?i)\b(api[_-]?key|apikey|secret|secret[_-]?key|client[_-]?secret|"
    r"access[_-]?token|auth[_-]?token|refresh[_-]?token|private[_-]?key|"
    r"passphrase|password|passwd)\b\s*[:=]\s*[\"']([^\"'\s]{8,})[\"']"
)
PLACEHOLDER = re.compile(
    r"(?i)^(<|>|\*+|\.{3}$|your|example|test|dummy|fake|sample|placeholder|"
    r"changeme|todo|xxx|none|null|nil|true|false)"
)

# --- what a file can be -----------------------------------------------------

SECRET_FILES = (
    (re.compile(r"(?i)^tmp_.+\.json$"), "a scratch subscription dump"),
    (re.compile(r"(?i)^.*_sub.*\.json$"), "a downloaded subscription"),
    (re.compile(r"(?i)^(?:sub|subs|subscription|subscriptions)\.json$"),
     "a downloaded subscription"),
    (re.compile(r"(?i)^\.env(?:\..+)?$"), "an environment file"),
    (re.compile(r"(?i)\.(?:pem|p12|pfx|jks|keystore|ovpn|mobileprovision|provisionprofile)$"),
     "a key, certificate or provisioning profile"),
    (re.compile(r"(?i)^key\.properties$"), "Android release signing config"),
    (re.compile(r"(?i)^(?:wg|wireguard).+\.conf$"), "a WireGuard config"),
)

GENERATED = re.compile(
    r"""(?ix)
    \.(?:lock|sum|pbxproj|dat|aar|jar|xcframework|png|jpe?g|gif|webp|heic|
         ttf|otf|woff2?|mp4|mov|zip|gz|tar|pdf|so|dylib|dll|exe|bin)$
    | \.g\.(?:dart|kt|swift)$
    | \.(?:freezed|mocks|config)\.dart$
    """
)
TEST_PATH = re.compile(
    r"""(?x)
    ^(?:test|tests)/ | /(?:test|tests)/ | /fixtures?/
    | _(?:test|tests)\.(?:go|dart|py|rb|js|ts)$
    | (?:Test|Tests)\.(?:kt|java)$
    """
)


@dataclass(frozen=True)
class Finding:
    rule: str
    path: str
    line: int
    evidence: str
    why: str


def mask(value: str) -> str:
    """Keep enough to recognise the finding, not enough to use it."""
    value = value.strip()
    if len(value) <= 12:
        return "*" * len(value)
    return value[:4] + "\u2026" + value[-2:]


def _entropy(value: str) -> float:
    counts = {}
    for char in value:
        counts[char] = counts.get(char, 0) + 1
    return -sum((n / len(value)) * math.log2(n / len(value)) for n in counts.values())


def _looks_random(value: str) -> bool:
    if any(char in value for char in "$<>(){}/\\ \t"):
        return False
    if PLACEHOLDER.match(value):
        return False
    mixed = (re.search(r"\d", value) and re.search(r"[A-Z]", value)
             and re.search(r"[a-z]", value))
    return bool(mixed) or (len(value) >= 24 and _entropy(value) >= 3.4)


def is_generated(path: str) -> bool:
    return bool(GENERATED.search(path))


def is_test_path(path: str) -> bool:
    return bool(TEST_PATH.search(path))


def scan_path(path: str) -> list[Finding]:
    name = Path(path).name
    for pattern, why in SECRET_FILES:
        if pattern.search(name):
            return [Finding("secret-file", path, 0, mask(name), why)]
    return []


def scan_line(path: str, text: str) -> list[Finding]:
    if ALLOW_MARKER in text or is_generated(path):
        return []
    in_tests = is_test_path(path)
    findings = []
    for rule in RULES:
        if in_tests and rule.skip_tests:
            continue
        match = rule.pattern.search(text)
        if match:
            findings.append(
                Finding(rule.id, path, 0, mask(match.group(0)), rule.why)
            )
    if not in_tests:
        generic = GENERIC_SECRET.search(text)
        if generic and _looks_random(generic.group(2)):
            findings.append(
                Finding("generic-secret", path, 0, mask(generic.group(2)),
                        "a hardcoded credential")
            )
    return findings


def added_lines(diff_text: str):
    """Yield (path, line number, text) for every added line of a unified diff."""
    path = None
    number = 0
    for raw in diff_text.splitlines():
        if raw.startswith("+++ "):
            target = raw[4:].strip()
            path = None if target == "/dev/null" else target[2:]
            continue
        if raw.startswith("@@ "):
            match = re.search(r"\+(\d+)", raw)
            number = int(match.group(1)) if match else 0
            continue
        if raw.startswith("@@"):  # a commit marker ("@@COMMIT\x01...")
            path = None
            continue
        if raw.startswith("+") and not raw.startswith("+++"):
            if path is not None:
                yield path, number, raw[1:]
            number += 1
        elif raw.startswith(" "):
            number += 1


def _git(*args):
    result = subprocess.run(
        ["git", *args], capture_output=True, text=True, errors="replace"
    )
    if result.returncode != 0:
        raise SystemExit(f"secrets scan: git {' '.join(args)} failed: "
                         f"{result.stderr.strip()}")
    return result.stdout


def _scan_lines(lines):
    findings = []
    seen = set()
    for path, number, text in lines:
        for finding in scan_path(path) + scan_line(path, text):
            key = (finding.rule, finding.path, finding.line, finding.evidence)
            if key in seen:
                continue
            seen.add(key)
            findings.append(
                Finding(finding.rule, path, number, finding.evidence, finding.why)
            )
    return findings


def scan_staged():
    diff = _git("diff", "--cached", "--no-color", "--no-ext-diff",
                "--unified=0", "--diff-filter=ACMR")
    return _scan_lines(added_lines(diff))


def scan_range(base: str, head: str):
    empty = re.fullmatch(r"0+", base or "") or not base
    if empty:
        diff = _git("show", "--format=", "--no-color", "--no-ext-diff",
                    "--unified=0", head)
    else:
        diff = _git("diff", "--no-color", "--no-ext-diff", "--unified=0",
                    "--diff-filter=ACMR", base, head)
    return _scan_lines(added_lines(diff))


def scan_history():
    diff = _git("log", "--all", "--patch", "--unified=0", "--no-color",
                "--no-ext-diff", "--pretty=format:@@COMMIT%x01%H")
    return _scan_lines(added_lines(diff))


def scan_tree():
    findings = []
    for raw in _git("ls-files", "-z").split("\0"):
        if not raw:
            continue
        findings.extend(scan_path(raw))
        if is_generated(raw):
            continue
        try:
            data = (Path(raw)).read_bytes()
        except OSError:
            continue
        if b"\0" in data[:8000] or len(data) > 8_000_000:
            continue
        for number, text in enumerate(data.decode("utf-8", "replace").splitlines(), 1):
            for finding in scan_line(raw, text):
                findings.append(
                    Finding(finding.rule, raw, number, finding.evidence, finding.why)
                )
    return findings


def report(findings, scope: str) -> None:
    if not findings:
        print(f"secrets scan: clean ({scope})")
        return
    print(f"secrets scan: {len(findings)} finding(s) {scope}\n")
    for finding in sorted(findings, key=lambda f: (f.path, f.line, f.rule)):
        where = f"{finding.path}:{finding.line}" if finding.line else finding.path
        print(f"  {where}  [{finding.rule}]  {finding.why}")
        print(f"      {finding.evidence}")
    print(
        "\nA subscription dump, a client config and a credential must not enter "
        "this repository:\ndeleting the file later does not remove it from the "
        "history, the tags or the release archives.\n"
        "Keep a deliberate fixture by marking its line `secrets-scan: allow`."
    )


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(
        prog="secrets_scan.py",
        description="Block subscription dumps and credentials from entering git.",
    )
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--staged", action="store_true",
                       help="added lines of the staged changes (pre-commit)")
    group.add_argument("--tree", action="store_true",
                       help="every tracked file as it is now")
    group.add_argument("--history", action="store_true",
                       help="every added line ever, in all refs (slow)")
    group.add_argument("--range", nargs=2, metavar=("BASE", "HEAD"),
                       help="added lines between two revisions (CI)")
    args = parser.parse_args(argv)

    if args.staged:
        findings, scope = scan_staged(), "in the staged changes"
    elif args.tree:
        findings, scope = scan_tree(), "in the tracked files"
    elif args.history:
        findings, scope = scan_history(), "in the history"
    else:
        findings, scope = scan_range(args.range[0], args.range[1]), "in the change"

    report(findings, scope)
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
