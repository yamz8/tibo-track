"""Keep each translated interface and its placeholders in sync with English."""
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
CATALOGS = ROOT / "i18n"


def read(path):
    def unique(pairs):
        if len(dict(pairs)) != len(pairs):
            raise ValueError(f"Duplicate key in {path.name}")
        return dict(pairs)

    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)


def placeholders(text):
    return sorted(re.findall(r"%[0-9]+", text))


class CatalogTests(unittest.TestCase):
    def test_keys_and_placeholders(self):
        english = read(CATALOGS / "en.json")
        for file in sorted(CATALOGS.glob("*.json")):
            translated = read(file)
            self.assertEqual(english.keys(), translated.keys(), file.name)
            for key, source in english.items():
                with self.subTest(language=file.stem, key=key):
                    value = translated[key]
                    self.assertIsInstance(value, type(source))
                    if isinstance(source, dict):
                        self.assertIn("other", value)
                        source = source["other"]
                        variants = value.values()
                    else:
                        variants = [value]
                    for text in variants:
                        self.assertIsInstance(text, str)
                        self.assertTrue(text.strip())
                        self.assertEqual(placeholders(text), placeholders(source))

    def test_plugin_identity(self):
        manifest = read(ROOT / "manifest.json")
        self.assertEqual(manifest["name"], manifest["barWidget"]["displayName"])
        entry = (ROOT / manifest["entryPoints"]["barWidget"]).read_text()
        self.assertIn(f'moduleName: "{manifest["id"]}"', entry)
        for file in CATALOGS.glob("*.json"):
            self.assertEqual(read(file)["title"], manifest["name"], file.name)
