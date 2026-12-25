from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

# verify_public_hygiene imports its sibling module by bare name.
sys.path.insert(0, str(Path(__file__).resolve().parent))

from public_hygiene_support import hidden_public_source_issues
from verify_public_hygiene import (
    _candidate_name_issues,
    _is_public_text,
    _local_link_target,
    _secret_content_issues,
)


def name_issues(relative: str) -> list[str]:
    path = Path(relative)
    return _candidate_name_issues(relative, set(path.parts), path.name.lower(), path.suffix.lower())


class LocalLinkTargetTests(unittest.TestCase):
    def test_blank_target_has_no_local_target(self) -> None:
        self.assertIsNone(_local_link_target(" "))

    def test_relative_target_with_title_is_kept(self) -> None:
        self.assertEqual(_local_link_target('docs/a.md "Title"'), "docs/a.md")


class HiddenSourceTests(unittest.TestCase):
    def issues(self, *names: str) -> list[str]:
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name in names:
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("synthetic", encoding="utf-8")
            return hidden_public_source_issues(root, set(), ("App",), {".swift", ".plist"})

    def test_personal_xcode_state_is_not_a_hidden_source(self) -> None:
        self.assertEqual(self.issues("App/A.xcodeproj/xcuserdata/me.xcuserdatad/xcschemes/state.plist"), [])

    def test_other_ignored_sources_are_still_reported(self) -> None:
        for name in ("App/Hidden.swift", "App/xcuserdata.swift", "App/my-xcuserdata/Hidden.plist"):
            with self.subTest(name):
                self.assertEqual(self.issues(name), [f"public source/doc is hidden by ignore rules: {name}"])


class NameRuleTests(unittest.TestCase):
    def assert_flagged(self, relative: str, label: str) -> None:
        self.assertEqual(name_issues(relative), [f"{label}: {relative}"])

    def test_secret_suffixes_are_rejected(self) -> None:
        for suffix in (".pfx", ".ppk", ".kdbx", ".provisionprofile"):
            with self.subTest(suffix):
                self.assert_flagged(f"App/signing{suffix}", "credential/signing material is public")

    def test_secret_file_names_are_rejected(self) -> None:
        for name in ("Secrets.xcconfig", ".netrc"):
            with self.subTest(name):
                self.assert_flagged(f"App/{name}", "credential/signing material is public")

    def test_media_suffixes_are_rejected_even_in_image_folders(self) -> None:
        for suffix in (".m4v", ".aac", ".caf", ".jpg", ".jpeg", ".heic", ".heif", ".gif", ".tiff"):
            with self.subTest(suffix):
                self.assert_flagged(f"docs/demo/shots/lesson{suffix.upper()}", "classroom media/export format is public")

    def test_images_outside_the_public_folders_are_rejected(self) -> None:
        for relative in ("board.png", "docs/board.webp", "Sources/Assets.xcassets/board.png", "App/board.png"):
            with self.subTest(relative):
                self.assert_flagged(relative, "image outside the public image folders")

    def test_images_in_the_public_folders_are_accepted(self) -> None:
        for relative in (
            "App/Unterrichtsvideographie/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
            "docs/demo/shots/live.webp",
            "docs/brand/mark.png",
        ):
            with self.subTest(relative):
                self.assertEqual(name_issues(relative), [])


class ContentRuleTests(unittest.TestCase):
    # Samples are assembled at run time so that this file passes the check it tests.
    def assert_flagged(self, sample: str, label: str) -> None:
        self.assertEqual(_secret_content_issues(f"first\n{sample}\n", "a.swift"), [f"{label} in public text: a.swift:2"])

    def test_scripts_and_vector_images_are_read_as_text(self) -> None:
        for name in ("demo.js", "favicon.svg"):
            with self.subTest(name):
                self.assertTrue(_is_public_text(Path(name)))

    def test_private_key_header_is_rejected(self) -> None:
        for kind in ("", "RSA ", "OPENSSH "):
            with self.subTest(kind):
                self.assert_flagged("-----BEGIN " + kind + "PRIVATE KEY-----", "private key")

    def test_certificate_header_is_rejected(self) -> None:
        self.assert_flagged("-----BEGIN " + "CERTIFICATE-----", "certificate")

    def test_aws_access_key_id_is_rejected(self) -> None:
        self.assert_flagged('let id = "' + "AKIA" + "A1" * 8 + '"', "AWS access key id")

    def test_github_tokens_are_rejected(self) -> None:
        for sample in ("ghp_" + "a1" * 18, "github_pat_" + "a1_" * 10):
            with self.subTest(sample[:4]):
                self.assert_flagged(sample, "GitHub token")

    def test_ordinary_text_is_accepted(self) -> None:
        text = "BEGIN TRANSACTION\nAKIA is a prefix\nghp_short\npublic key\n"
        self.assertEqual(_secret_content_issues(text, "a.md"), [])


if __name__ == "__main__":
    unittest.main()
