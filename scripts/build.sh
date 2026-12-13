#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

UPSTREAM_SCALA_VERSION="${UPSTREAM_SCALA_VERSION:-2.13.18}"
ARTIFACT_VERSION="${SCALA_REFLECT_VERSION:-${UPSTREAM_SCALA_VERSION}-goodcover.1-SNAPSHOT}"
OUT_DIR="${1:-$(pwd)/dist}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

echo "Building com.goodcover:scala-reflect:${ARTIFACT_VERSION} (upstream ${UPSTREAM_SCALA_VERSION})"

REFLECT_JAR="$(cs fetch --intransitive "org.scala-lang:scala-reflect:${UPSTREAM_SCALA_VERSION}")"
REFLECT_SRC="$(cs fetch --sources --intransitive "org.scala-lang:scala-reflect:${UPSTREAM_SCALA_VERSION}")"
LIB_JAR="$(cs fetch --intransitive "org.scala-lang:scala-library:${UPSTREAM_SCALA_VERSION}")"
SCALAC_CP="$(cs fetch "org.scala-lang:scala-compiler:${UPSTREAM_SCALA_VERSION}" | tr '\n' ':')"

mkdir -p \
  "$WORK_DIR/src" \
  "$WORK_DIR/classes" \
  "$WORK_DIR/tool-classes" \
  "$WORK_DIR/jar-content" \
  "$WORK_DIR/src-content" \
  "$WORK_DIR/javadoc-content"

# 1. Extract and patch JavaMirrors.scala from upstream scala-reflect sources.
(cd "$WORK_DIR/src" && jar xf "$REFLECT_SRC" scala/reflect/runtime/JavaMirrors.scala)
patch -p1 -d "$WORK_DIR/src" < patches/JavaMirrors.scala.patch

# 2. Compile patched JavaMirrors.scala with matching Scala 2.13 compiler.
java -cp "$SCALAC_CP" scala.tools.nsc.Main \
  -classpath "$REFLECT_JAR:$LIB_JAR" \
  -d "$WORK_DIR/classes" \
  -release 17 \
  "$WORK_DIR/src/scala/reflect/runtime/JavaMirrors.scala"

# 3. Extract all Scala 2.13 stdlib @ScalaSignature/@ScalaLongSignature pickles.
javac --release 17 -d "$WORK_DIR/tool-classes" src/main/java/com/goodcover/scalareflect/ExtractSigs.java
java -cp "$WORK_DIR/tool-classes" com.goodcover.scalareflect.ExtractSigs \
  "$LIB_JAR" \
  "$REFLECT_JAR" \
  "$WORK_DIR/jar-content/META-INF/scala213-sigs"

# 4. Repackage binary jar (upstream scala-reflect + patched JavaMirrors*.class + stdlib sigs).
(cd "$WORK_DIR/jar-content" && jar xf "$REFLECT_JAR")
rm -f "$WORK_DIR/jar-content/scala/reflect/runtime/JavaMirrors"*.class
cp "$WORK_DIR/classes/scala/reflect/runtime/JavaMirrors"*.class "$WORK_DIR/jar-content/scala/reflect/runtime/"

MAVEN_DIR="$OUT_DIR/maven/com/goodcover/scala-reflect/${ARTIFACT_VERSION}"
PREFIX="scala-reflect-${ARTIFACT_VERSION}"
mkdir -p "$MAVEN_DIR"

(cd "$WORK_DIR/jar-content" && jar cfm "$MAVEN_DIR/${PREFIX}.jar" META-INF/MANIFEST.MF .)

# 5. Repackage sources jar with patched JavaMirrors.scala.
(cd "$WORK_DIR/src-content" && jar xf "$REFLECT_SRC")
cp "$WORK_DIR/src/scala/reflect/runtime/JavaMirrors.scala" "$WORK_DIR/src-content/scala/reflect/runtime/JavaMirrors.scala"
(cd "$WORK_DIR/src-content" && jar cf "$MAVEN_DIR/${PREFIX}-sources.jar" .)

# 6. Minimal javadoc jar for Maven completeness.
cat > "$WORK_DIR/javadoc-content/README.txt" << EOF
Goodcover Scala 2.13 scala-reflect compatibility shim (${ARTIFACT_VERSION}).
See upstream org.scala-lang:scala-reflect:${UPSTREAM_SCALA_VERSION} for API documentation.
EOF
(cd "$WORK_DIR/javadoc-content" && jar cf "$MAVEN_DIR/${PREFIX}-javadoc.jar" .)

# 7. Write POM (intentionally omits scala-library dependency so consumers keep Scala 3.8+/3.9's scala-library).
cat > "$MAVEN_DIR/${PREFIX}.pom" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0"
         xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
         xsi:schemaLocation="http://maven.apache.org/POM/4.0.0 http://maven.apache.org/xsd/maven-4.0.0.xsd">
  <modelVersion>4.0.0</modelVersion>
  <groupId>com.goodcover</groupId>
  <artifactId>scala-reflect</artifactId>
  <version>${ARTIFACT_VERSION}</version>
  <packaging>jar</packaging>
  <name>scala-reflect (Scala 3.8+ stdlib compat)</name>
  <description>Scala ${UPSTREAM_SCALA_VERSION} scala-reflect with bundled Scala 2.13 stdlib pickles and JavaMirrors compat patch (scala/scala3#25896)</description>
  <url>https://github.com/goodcover/scala-reflect-compat</url>
  <licenses>
    <license>
      <name>Apache-2.0</name>
      <url>https://www.apache.org/licenses/LICENSE-2.0</url>
    </license>
  </licenses>
  <scm>
    <url>https://github.com/goodcover/scala-reflect-compat</url>
    <connection>scm:git:https://github.com/goodcover/scala-reflect-compat.git</connection>
  </scm>
</project>
EOF

echo "Staged artifacts in $MAVEN_DIR:"
ls -lh "$MAVEN_DIR"
