#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

UPSTREAM_SCALA_VERSION="${UPSTREAM_SCALA_VERSION:-2.13.18}"
SCALA3_VERSION="${SCALA3_VERSION:-3.9.0}"
SPARK_VERSION="${SPARK_VERSION:-4.3.0}"
DELTA_VERSION="${DELTA_VERSION:-4.5.0}"
ARTIFACT_VERSION="${SCALA_REFLECT_VERSION:-${UPSTREAM_SCALA_VERSION}-goodcover.1-SNAPSHOT}"
OUT_DIR="${1:-$(pwd)/dist}"

PATCHED_JAR="$OUT_DIR/maven/com/goodcover/scala-reflect/${ARTIFACT_VERSION}/scala-reflect-${ARTIFACT_VERSION}.jar"
if [[ ! -f "$PATCHED_JAR" ]]; then
  echo "Missing built jar at $PATCHED_JAR; run ./scripts/build.sh first" >&2
  exit 1
fi

# 1. Verify no upstream classes were dropped compared to org.scala-lang:scala-reflect.
UPSTREAM_JAR="$(cs fetch --intransitive "org.scala-lang:scala-reflect:${UPSTREAM_SCALA_VERSION}")"
python3 - "$UPSTREAM_JAR" "$PATCHED_JAR" << 'EOF'
import sys, zipfile
up = {n for n in zipfile.ZipFile(sys.argv[1]).namelist() if n.endswith(".class")}
patched = {n for n in zipfile.ZipFile(sys.argv[2]).namelist() if n.endswith(".class")}
# Allow anonymous/local class numbering differences inside JavaMirrors while requiring all other classes.
missing = sorted(n for n in (up - patched) if not n.startswith("scala/reflect/runtime/JavaMirrors$"))
if missing:
    raise SystemExit(f"Missing upstream classes in patched jar: {missing[:20]}")
sigs = [n for n in zipfile.ZipFile(sys.argv[2]).namelist() if n.startswith("META-INF/scala213-sigs/") and n.endswith(".sig")]
if len(sigs) < 700:
    raise SystemExit(f"Expected >= 700 bundled sigs, found {len(sigs)}")
print(f"JAR integrity OK: {len(patched)} classes, {len(sigs)} bundled Scala 2.13 stdlib signatures")
EOF

# 2. Run Scala 3.9 + Spark 4.3 + Delta 4.5 compatibility test with ONLY scala-library:3.9.0 (no 2.13 stdlib, no upstream scala-reflect).
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_CP="$(
  cs fetch \
    "org.scala-lang:scala-library:${SCALA3_VERSION}" \
    "org.apache.spark:spark-sql_2.13:${SPARK_VERSION}" \
    "io.delta:delta-spark_4.3_2.13:${DELTA_VERSION}" \
  | grep -v "/scala-reflect-" \
  | grep -v "/scala-library-2\.13\." \
  | tr '\n' ':'
)"

SCALAC3_CP="$(cs fetch "org.scala-lang:scala3-compiler_3:${SCALA3_VERSION}" | tr '\n' ':')"
java -cp "$SCALAC3_CP" dotty.tools.dotc.Main \
  -release 17 \
  -classpath "${PATCHED_JAR}:${TEST_CP}" \
  -d "$TMP_DIR" \
  tests/Scala39CompatTest.scala
java -cp "${TMP_DIR}:${PATCHED_JAR}:${TEST_CP}" Scala39CompatTest
