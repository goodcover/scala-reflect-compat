#!/usr/bin/env python3
"""Verify and upload the tested Goodcover scala-reflect Maven artifacts."""
import argparse
import base64
import hashlib
import http.client
import io
import os
from pathlib import Path
import re
import time
from urllib.parse import urlsplit
import xml.etree.ElementTree as ET


MODULE = "scala-reflect"
SUFFIXES = {".jar", ".pom", "-sources.jar", "-javadoc.jar"}
VERSION = r"2\.13\.[0-9]+-goodcover\.[1-9][0-9]*(?:-[0-9a-f]{12})?-SNAPSHOT"
MAVEN_NS = {"m": "http://maven.apache.org/POM/4.0.0"}


def digest(path, algorithm="sha256"):
    value = hashlib.new(algorithm)
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def artifact_files(root, version):
    expected = {
        f"maven/com/goodcover/{MODULE}/{version}/{MODULE}-{version}{suffix}"
        for suffix in SUFFIXES
    }
    actual = {str(path.relative_to(root)) for path in (root / "maven").rglob("*") if path.is_file()}
    if actual != expected:
        raise ValueError(f"Missing or unexpected Maven artifacts: expected {sorted(expected)}, got {sorted(actual)}")
    files = [root / name for name in sorted(expected)]
    for path in files:
        parents = (parent for parent in (path, *path.parents) if parent == root or root in parent.parents)
        if any(parent.is_symlink() for parent in parents) or path.stat().st_size == 0:
            raise ValueError("Invalid Maven artifact")
    pom = ET.parse(root / f"maven/com/goodcover/{MODULE}/{version}/{MODULE}-{version}.pom").getroot()
    identity = tuple(pom.findtext(f"m:{key}", namespaces=MAVEN_NS) for key in ("groupId", "artifactId", "version"))
    if identity != ("com.goodcover", MODULE, version):
        raise ValueError(f"Unexpected POM coordinates: {identity}")
    return files


def prepare(root, revision):
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("Expected a full revision SHA")
    poms = list((root / f"maven/com/goodcover/{MODULE}").glob("*/*.pom"))
    if len(poms) != 1:
        raise ValueError("Expected one scala-reflect version")
    version = poms[0].parent.name
    if not re.fullmatch(VERSION, version):
        raise ValueError(f"Unsupported version format: {version}")
    files = artifact_files(root, version)
    (root / "version").write_text(version + "\n")
    (root / "revision").write_text(revision + "\n")
    (root / "SHA256SUMS").write_text("".join(f"{digest(path)}  {path.relative_to(root)}\n" for path in files))
    return version, files


def validate(root, revision):
    version = (root / "version").read_text().strip()
    if not re.fullmatch(VERSION, version):
        raise ValueError(f"Unsupported version format: {version}")
    if not re.fullmatch(r"[0-9a-f]{40}", revision) or (root / "revision").read_text().strip() != revision:
        raise ValueError("Artifacts are from a different revision")
    files = artifact_files(root, version)
    expected = "".join(f"{digest(path)}  {path.relative_to(root)}\n" for path in files)
    if (root / "SHA256SUMS").read_text() != expected:
        raise ValueError("Artifact checksum mismatch")
    return version, files


def repository_url(value):
    parsed = urlsplit(value)
    if (parsed.scheme != "https" or not parsed.hostname
            or parsed.port not in (None, 443) or parsed.username or parsed.password
            or parsed.query or parsed.fragment or not parsed.path.strip("/")):
        raise ValueError("Expected an HTTPS repository URL with a path and no inline credentials")
    return parsed


def put(url, path, authorization, body, size):
    parsed = repository_url(url)
    for attempt in range(4):
        connection = http.client.HTTPSConnection(parsed.netloc, timeout=120)
        try:
            body.seek(0)
            connection.request("PUT", parsed.path.rstrip("/") + "/" + path, body=body,
                               headers={"Authorization": authorization, "Content-Length": str(size),
                                        "Content-Type": "application/octet-stream"})
            response = connection.getresponse()
            status = response.status
            response.read(4096)
            if 200 <= status < 300:
                return
            if status != 429 and status < 500:
                raise ValueError(f"Publication rejected: HTTP {status}")
        except (OSError, http.client.HTTPException):
            if attempt == 3:
                raise RuntimeError("Repository connection failed") from None
        finally:
            connection.close()
        if attempt < 3:
            time.sleep(2 ** attempt)
    raise RuntimeError("Publication retries exhausted")


def publish(root, files):
    url = os.environ["REPOSITORY_URL_SNAPSHOT"]
    repository_url(url)
    authorization = "Basic " + base64.b64encode(
        (os.environ["REPOSITORY_USERNAME"] + ":" + os.environ["REPOSITORY_PASSWORD"]).encode()
    ).decode()
    for file in files:
        path = str(file.relative_to(root / "maven"))
        with file.open("rb") as source:
            put(url, path, authorization, source, file.stat().st_size)
        for algorithm in ("sha1", "md5"):
            value = digest(file, algorithm).encode()
            put(url, path + "." + algorithm, authorization, io.BytesIO(value), len(value))
        print("Published " + path, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifacts", type=Path)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--prepare", action="store_true")
    mode.add_argument("--verify-only", action="store_true")
    mode.add_argument("--publish", action="store_true")
    mode.add_argument("--publish-candidate", action="store_true",
                      help="Operator publication to a snapshot version containing the commit SHA")
    args = parser.parse_args()
    if args.prepare:
        version, files = prepare(args.artifacts, os.environ["REVISION"])
    else:
        version, files = validate(args.artifacts, os.environ["REVISION"])
    print(f"Verified {len(files)} Maven artifacts for {version}", flush=True)
    if args.publish_candidate:
        if (os.environ["EVENT_TYPE"] != "manual-snapshot"
                or not version.endswith("-" + os.environ["REVISION"][:12] + "-SNAPSHOT")):
            raise ValueError("Candidate publication requires a commit-specific snapshot version")
        publish(args.artifacts, files)
    elif args.publish:
        if os.environ["EVENT_TYPE"] != "push" or os.environ["TARGET_BRANCH"] not in ("master", "refs/heads/master"):
            raise ValueError("Publication requires a master push")
        publish(args.artifacts, files)


if __name__ == "__main__":
    main()
