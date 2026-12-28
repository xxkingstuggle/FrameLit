#!/usr/bin/env python3
"""Sign FrameLit with a valid Apple development identity for the expected team."""

from __future__ import annotations

import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path


EXPECTED_TEAM_ID = "ZNSTKHPLY3"
IDENTITY_LINE = re.compile(r'^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"([^"]+)"')
PEM_CERTIFICATE = re.compile(
    br"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", re.DOTALL
)


class SigningError(RuntimeError):
    pass


def run(command: list[str]) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(command, capture_output=True, text=True, check=False)
    if result.returncode != 0:
        details = (result.stderr or result.stdout).strip()
        raise SigningError(f"命令失败（退出码 {result.returncode}）：{' '.join(command)}\n{details}")
    return result


def valid_identities() -> list[tuple[str, str]]:
    result = run(["security", "find-identity", "-v", "-p", "codesigning"])
    identities: list[tuple[str, str]] = []
    for line in result.stdout.splitlines():
        match = IDENTITY_LINE.match(line)
        if match:
            identities.append((match.group(1).upper(), match.group(2)))
    return identities


def certificate_team_id(fingerprint: str, name: str) -> str:
    """Read Team ID (the certificate OU) for the exact identity certificate."""
    openssl = Path("/usr/bin/openssl")
    if not openssl.is_file():
        raise SigningError("找不到系统 openssl，无法读取签名证书的 Team OU。")
    certificates = run(["security", "find-certificate", "-a", "-c", name, "-p"])
    for certificate in PEM_CERTIFICATE.findall(certificates.stdout.encode()):
        details = subprocess.run(
            [str(openssl), "x509", "-noout", "-fingerprint", "-sha1", "-subject", "-nameopt", "RFC2253"],
            input=certificate,
            capture_output=True,
            check=False,
        )
        if details.returncode != 0:
            continue
        text = details.stdout.decode(errors="replace")
        fingerprint_match = re.search(r"^SHA1 Fingerprint=([0-9A-F:]+)$", text, re.MULTILINE | re.IGNORECASE)
        if not fingerprint_match:
            continue
        certificate_fingerprint = fingerprint_match.group(1).replace(":", "").upper()
        if certificate_fingerprint != fingerprint:
            continue
        subject_match = re.search(r"^subject=\s*(.+)$", text, re.MULTILINE)
        ou_match = re.search(r"(?:^|,)OU=([^,]+)(?:,|$)", subject_match.group(1)) if subject_match else None
        if not ou_match:
            raise SigningError(f"签名证书没有可读取的 subject OU：{name} [{fingerprint}]")
        return ou_match.group(1)
    raise SigningError(
        f"无法在钥匙串证书中按 SHA-1 精确匹配身份 {name!r} [{fingerprint}]。"
    )


def choose_identity() -> tuple[str, str]:
    identities = valid_identities()
    requested = os.environ.get("SIGNING_IDENTITY", "").strip()

    if requested:
        normalized = requested.upper()
        matches = [
            item
            for item in identities
            if item[0] == normalized or item[1] == requested
        ]
        if len(matches) != 1:
            if not matches:
                raise SigningError(
                    f"SIGNING_IDENTITY={requested!r} 未匹配到有效代码签名身份；"
                    "请使用 `security find-identity -v -p codesigning` 中的 SHA-1 指纹或完整名称。"
                )
            raise SigningError(
                f"SIGNING_IDENTITY={requested!r} 匹配到多个身份；请改用唯一 SHA-1 指纹。"
            )
        fingerprint, name = matches[0]
    else:
        matches = []
        for item in identities:
            if item[1].startswith("Apple Development: ") and certificate_team_id(*item) == EXPECTED_TEAM_ID:
                matches.append(item)
        if len(matches) != 1:
            if not matches:
                raise SigningError(
                    f"没有找到 Team {EXPECTED_TEAM_ID} 的有效 Apple Development 身份；"
                    "make sign 不会退回 ad hoc。"
                )
            choices = "\n".join(f"  {fingerprint}  {name}" for fingerprint, name in matches)
            raise SigningError(
                f"找到多个 Team {EXPECTED_TEAM_ID} 的有效 Apple Development 身份；"
                "请通过 SIGNING_IDENTITY 指定一个唯一 SHA-1 指纹：\n" + choices
            )
        fingerprint, name = matches[0]

    if not name.startswith("Apple Development: "):
        raise SigningError(
            f"身份 {name!r} 不是 Apple Development 身份；请通过 SIGNING_IDENTITY 选择同一 Team 的开发证书。"
        )
    team_id = certificate_team_id(fingerprint, name)
    if team_id != EXPECTED_TEAM_ID:
        raise SigningError(
            f"身份 {name!r} 的 Team 为 {team_id or '未知'}，要求固定 Team {EXPECTED_TEAM_ID}；拒绝签名。"
        )
    return fingerprint, name


def bundle_identifier(bundle: Path) -> str:
    info_path = bundle / "Contents" / "Info.plist"
    try:
        with info_path.open("rb") as stream:
            info = plistlib.load(stream)
    except (OSError, plistlib.InvalidFileException) as error:
        raise SigningError(f"无法读取 bundle Info.plist：{info_path}（{error}）") from error
    identifier = info.get("CFBundleIdentifier")
    if not isinstance(identifier, str) or not identifier:
        raise SigningError(f"bundle 缺少有效 CFBundleIdentifier：{info_path}")
    return identifier


def signature_details(bundle: Path, identity_name: str) -> tuple[str, str]:
    display = run(["codesign", "--display", "--verbose=4", str(bundle)])
    display_text = display.stdout + display.stderr
    team_match = re.search(r"^TeamIdentifier=(.+)$", display_text, re.MULTILINE)
    team_id = team_match.group(1).strip() if team_match else ""
    if team_id != EXPECTED_TEAM_ID:
        raise SigningError(
            f"签名 TeamIdentifier 为 {team_id or '缺失'}，要求 {EXPECTED_TEAM_ID}：{bundle}"
        )

    requirements = run(["codesign", "--display", "--requirements", "-", str(bundle)])
    requirement_text = requirements.stdout
    if "designated" not in requirement_text:
        requirement_text = requirements.stderr
    designated_match = re.search(r"designated\s*=>\s*(.+)", requirement_text, re.DOTALL)
    if not designated_match:
        raise SigningError(f"无法读取 designated requirement：{bundle}\n{requirement_text.strip()}")
    designated = designated_match.group(1).strip()
    if re.search(r"\bcdhash\b", designated, re.IGNORECASE):
        raise SigningError(f"designated requirement 仍绑定 cdhash，权限连续性不稳定：{bundle}")

    identifier = bundle_identifier(bundle)
    identifier_match = re.search(r'\bidentifier\s+"([^"]+)"', designated)
    if not identifier_match or identifier_match.group(1) != identifier:
        raise SigningError(
            f"designated requirement 未匹配 bundle ID {identifier!r}：{bundle}\n{designated}"
        )
    if "anchor apple generic" not in designated:
        raise SigningError(
            f"designated requirement 未锚定 Apple 证书链：{bundle}\n{designated}"
        )
    certificate_cn = re.search(
        r'certificate\s+leaf\[subject\.CN\]\s*=\s*"([^"]+)"', designated
    )
    if not certificate_cn or certificate_cn.group(1) != identity_name:
        raise SigningError(
            f"designated requirement 未锁定所选 Apple Development 证书 CN：{bundle}\n{designated}"
        )
    if "certificate 1[field.1.2.840.113635.100.6.2.1]" not in designated:
        raise SigningError(
            f"designated requirement 缺少 Apple Development 证书扩展约束：{bundle}\n{designated}"
        )
    return team_id, designated


def sign_bundle(identity: str, identity_name: str, bundle: Path) -> None:
    if not bundle.is_dir():
        raise SigningError(f"签名目标不存在或不是 bundle 目录：{bundle}")
    run(["codesign", "--force", "--sign", identity, "--timestamp=none", str(bundle)])
    run(["codesign", "--verify", "--strict", "--verbose=2", str(bundle)])
    signature_details(bundle, identity_name)


def main() -> int:
    import argparse

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--helper", required=True, type=Path, help="FrameLitLauncher.app bundle")
    parser.add_argument("--app", required=True, type=Path, help="FrameLit.app bundle")
    args = parser.parse_args()

    try:
        identity, name = choose_identity()
        print(f"Signing with {name} [{identity}] (Team {EXPECTED_TEAM_ID})")
        # Nested code must be signed before the containing app seals its resources.
        sign_bundle(identity, name, args.helper)
        print(f"Strict signature verified: {args.helper}")
        sign_bundle(identity, name, args.app)
        run(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(args.app)])
        print(f"Strict deep signature verified: {args.app}")
        for bundle in (args.helper, args.app):
            team_id, designated = signature_details(bundle, name)
            print(f"Team {team_id}; stable designated requirement verified: {bundle}")
            print(f"  {designated}")
    except SigningError as error:
        print(f"signing error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
