import tempfile
import unittest
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import publish  # noqa: E402


REV = "a" * 40
VER = "2.13.18-goodcover.1-SNAPSHOT"


def make_artifacts(root: Path, version: str = VER):
    d = root / "maven/com/goodcover/scala-reflect" / version
    d.mkdir(parents=True)
    for suffix in (".jar", "-sources.jar", "-javadoc.jar"):
        (d / f"scala-reflect-{version}{suffix}").write_bytes(b"PK\x03\x04dummy")
    (d / f"scala-reflect-{version}.pom").write_text(
        f"""<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <groupId>com.goodcover</groupId>
  <artifactId>scala-reflect</artifactId>
  <version>{version}</version>
</project>
"""
    )


class PublishTest(unittest.TestCase):
    def test_prepare_and_validate_roundtrip(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            make_artifacts(root)
            version, files = publish.prepare(root, REV)
            self.assertEqual(version, VER)
            self.assertEqual(len(files), 4)
            validated_version, validated_files = publish.validate(root, REV)
            self.assertEqual(validated_version, VER)
            self.assertEqual(validated_files, files)

    def test_validate_detects_tampering(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            make_artifacts(root)
            publish.prepare(root, REV)
            jar = root / "maven/com/goodcover/scala-reflect" / VER / f"scala-reflect-{VER}.jar"
            jar.write_bytes(b"tampered")
            with self.assertRaises(ValueError):
                publish.validate(root, REV)

    def test_repository_url_enforces_https_without_inline_creds(self):
        publish.repository_url("https://maven.example.test/private")
        with self.assertRaises(ValueError):
            publish.repository_url("http://maven.example.test/private")
        with self.assertRaises(ValueError):
            publish.repository_url("https://user:pass@maven.example.test/private")
        with self.assertRaises(ValueError):
            publish.repository_url("https://maven.example.test/")


if __name__ == "__main__":
    unittest.main()
