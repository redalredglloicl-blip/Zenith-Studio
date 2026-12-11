import ast
import json
import re
import struct
import subprocess
import sys
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class CleanupIntegrityTests(unittest.TestCase):
    def test_removed_feature_trees_are_absent(self):
        for relative in (
            "App/AI",
            "LiveActivityExtension",
            "Resources/AIProviders",
            "Resources/AgentSkills",
            "Resources/Personas",
            "Resources/RemoteWeb",
        ):
            self.assertFalse((ROOT / relative).exists(), relative)

    def test_build_inputs_are_explicit_and_present(self):
        source = (ROOT / "scripts/build.py").read_text(encoding="utf-8")
        self.assertNotIn("App/AI", source)
        tree = ast.parse(source)
        values = {}
        for node in tree.body:
            if isinstance(node, ast.Assign):
                for target in node.targets:
                    if isinstance(target, ast.Name) and target.id in {"application_sources", "resources"}:
                        values[target.id] = ast.literal_eval(node.value)

        self.assertIn("application_sources", values)
        self.assertIn("resources", values)
        for relative in values["application_sources"]:
            self.assertTrue((ROOT / relative).is_file(), relative)
        for relative in values["resources"]:
            self.assertTrue((ROOT / "Resources" / relative).is_dir(), relative)

    def test_production_sources_have_no_removed_ai_symbols(self):
        forbidden = re.compile(
            r"TFAI|AIChat|TFAIProjectWorkspace|App/AI|TFTaskActivity|"
            r"AgentSkills|AIProviders|AIClassDumpInputs|TweakForgeAI|"
            r"\bMCP\b|\bPersona\b|الذكاء الاصطناعي|محادثة|تطبيق تجريبي"
        )
        roots = (ROOT / "App", ROOT / "ShareExtension", ROOT / "scripts")
        extensions = {".m", ".h", ".inc", ".swift", ".py", ".plist", ".json", ".entitlements"}
        hits = []
        for root in roots:
            for path in root.rglob("*"):
                if path.is_file() and path.suffix in extensions:
                    text = path.read_text(encoding="utf-8", errors="replace")
                    if forbidden.search(text):
                        hits.append(str(path.relative_to(ROOT)))
        self.assertEqual([], hits)

    def test_test_app_template_is_absent(self):
        for root in (ROOT / "App", ROOT / "Resources", ROOT / "scripts"):
            for path in root.rglob("*"):
                if path.is_file() and path.suffix in {".m", ".h", ".json", ".plist", ".py"}:
                    text = path.read_text(encoding="utf-8", errors="replace")
                    self.assertNotIn("ZenithTestApp", text, str(path))

    def test_arabic_scan_reports_only_active_files(self):
        output = subprocess.check_output(
            [sys.executable, str(ROOT / "scripts/arabic_ui_scan.py"), "--json"],
            cwd=ROOT,
            text=True,
        )
        result = json.loads(output)
        self.assertGreater(result["chinese_strings"], 0)
        for example in result["chinese_examples"]:
            self.assertTrue((ROOT / example["file"]).is_file(), example["file"])
            self.assertFalse(example["file"].startswith("App/AI/"), example["file"])

    def test_github_replacement_preserves_missing_local_ipa_settings(self):
        source = (ROOT / "App/GitHubRepositories.m").read_text(encoding="utf-8")
        for key in (
            "displayName",
            "bundleID",
            "sdkVersion",
            "sdkVersionExplicit",
            "minimumIOS",
            "frameworks",
            "libraries",
            "projectType",
            "githubOwner",
            "githubRepo",
            "githubBranch",
        ):
            self.assertIn(f'@"{key}"', source)
        self.assertIn("IPABackups", source)

    def test_final_tabs_and_list_level_github_actions_exist(self):
        source = (ROOT / "App/Studio.m").read_text(encoding="utf-8")
        self.assertIn('initWithTitle:@"بناء dylib"', source)
        self.assertIn('initWithTitle:@"بناء IPA"', source)
        self.assertIn('initWithTitle:@"الإعدادات"', source)
        self.assertIn('Button(@"تحليل ملف dylib"', source)
        self.assertIn('ZSTerminalBinaryParse(data', source)
        for action in ('@"overview"', '@"symbols"', '@"strings"', '@"functions"', '@"disassemble"'):
            self.assertIn(action, source)
        ipa = (ROOT / "App/IPAStudio.m").read_text(encoding="utf-8")
        for label in (
            "إعادة تسمية المشروع",
            "حذف المشروع",
            "تسجيل دخول GitHub واختيار مشروع/مستودع",
            "رفع إلى GitHub",
            "تنزيل التحديث",
        ):
            self.assertIn(label, ipa)
        self.assertIn("pendingGitHubAction", ipa)

    def test_terminal_ui_is_arabic_and_web_bridge_matches(self):
        terminal = (ROOT / "App/Terminal/Sandbox/ZSTerminalISHTerminal.m").read_text(encoding="utf-8")
        html = (ROOT / "Resources/Terminal/index.html").read_text(encoding="utf-8")
        self.assertNotRegex(terminal, r"[\u3400-\u9fff]")
        self.assertIn('name:@"zenithTerminal"', terminal)
        self.assertIn("messageHandlers.zenithTerminal", html)
        for symbol in ("zenithPaste", "zenithKey", "zenithWrite", "zenithFocus", "zenithClear"):
            self.assertIn(symbol, terminal)
            self.assertIn(symbol, html)

    def test_ui_has_no_system_red_or_orange_colors(self):
        roots = (ROOT / "App", ROOT / "ShareExtension")
        forbidden = re.compile(r"system(?:Red|Orange)Color")
        hits = []
        for root in roots:
            for path in root.rglob("*"):
                if path.is_file() and path.suffix in {".m", ".h", ".inc", ".swift"}:
                    if forbidden.search(path.read_text(encoding="utf-8", errors="replace")):
                        hits.append(str(path.relative_to(ROOT)))
        self.assertEqual([], hits)

    def test_icon_assets_are_rgb_and_all_catalog_files_exist(self):
        catalog = ROOT / "Resources/Assets.xcassets/AppIcon.appiconset"
        manifest = json.loads((catalog / "Contents.json").read_text(encoding="utf-8"))
        images = manifest["images"]
        self.assertTrue(images)
        for image in images:
            path = catalog / image["filename"]
            self.assertTrue(path.is_file(), str(path))
            data = path.read_bytes()
            self.assertEqual(b"\x89PNG\r\n\x1a\n", data[:8], str(path))
            self.assertNotIn(data[25], (4, 6), f"alpha channel in {path}")
        marketing = next(image for image in images if image.get("idiom") == "ios-marketing")
        data = (catalog / marketing["filename"]).read_bytes()
        self.assertEqual((1024, 1024), struct.unpack(">II", data[16:24]))
        self.assertEqual([], list(ROOT.glob("media-generation-zenith-studio-icon-*.webp")))


if __name__ == "__main__":
    unittest.main()
