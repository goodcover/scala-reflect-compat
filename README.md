# scala-reflect-compat

A binary-compatible build of Scala 2.13's `scala-reflect` (`com.goodcover:scala-reflect`) that runs cleanly against the **Scala 3.8+ / 3.9** standard library (`org.scala-lang:scala-library:3.9.0`).

## Why this exists

Starting with Scala 3.8, `scala-library` is compiled with Scala 3 (emitting TASTy instead of Scala 2 `@ScalaSignature` annotations) and `scala3-library_3` is an empty transitive wrapper.

While Apache Spark 4.3.0 avoids initializing Scala 2's `scala.reflect.runtime.universe` on normal execution paths (`SPARK-57548`), **Delta Lake 4.5.0** (`delta-spark_4.3_2.13:4.5.0`) still invokes `scala.reflect.runtime.universe` via `ExpressionEncoder[SingleAction]` (e.g. `Action$.logSchema`) on every Delta table operation. Against `scala-library:3.9.0`, upstream `org.scala-lang:scala-reflect:2.13.18` fails in two ways:

1. `scala.reflect.internal.FatalError: class Array does not have a member apply` during `JavaUniverse` initialization (`scala/scala3#25896`).
2. `java.lang.AssertionError: unsafe symbol Serializable (child of package object scala)` when unpickling Scala 2.13 case classes (like Delta's `SingleAction`) that reference type aliases from `package object scala` (`Serializable`, `Seq`, `Map`, etc.), because `scala/package.class` in `scala-library:3.9.0` carries no `@ScalaSignature`.

## How it works

This repo applies a minimal, auditable patch (`patches/JavaMirrors.scala.patch`) on top of official `org.scala-lang:scala-reflect:2.13.18`:

1. **Bundled Scala 2.13 stdlib pickles (`META-INF/scala213-sigs/*.sig`):** `ExtractSigs` extracts all decoded `@ScalaSignature` / `@ScalaLongSignature` pickles from official `org.scala-lang:scala-library:2.13.18`. In `JavaMirrors.unpickleClass`, when a `scala.*` class has no `@ScalaSignature` annotation at runtime, it falls back to the bundled pickle so `UnPickler` resolves `scala.package`, `Predef`, `Array`, collections, and type aliases identically to Scala 2.13.
2. **Java-reflection completer fixes (`dotty-staging/dotty@0234b951`):** Handles any remaining Scala 3-only classes without pickles cleanly (companion `Foo$` members, fake primitive marker classfiles, nested member classes, and F-bounded Java generic signatures).

The resulting JAR is a drop-in binary-compatible replacement for `org.scala-lang:scala-reflect:2.13.18` whose POM intentionally omits a `scala-library` dependency so Scala 3.8+/3.9 consumers keep `scala-library:3.9.0`.

## Build & Test

Using Nix (`flake.nix` provides JDK 17, Coursier, GNU `patch`, and Python 3):

```sh
nix develop --command ./scripts/build.sh
nix develop --command ./scripts/test.sh
```

`scripts/test.sh` verifies:
- All upstream `scala-reflect:2.13.18` classes and >= 700 bundled stdlib pickles are present.
- `tests/Scala39CompatTest.scala` passes on a **pure Scala 3.9.0** classpath (no `scala-library:2.13.x`, no upstream `scala-reflect`) against **Spark 4.3.0** and **Delta Lake 4.5.0** (`Action$.logSchema()`, `addFileSchema()`, `scala.Array.apply`, `scala.package.Serializable`, `::`).

## Publishing

Artifact coordinates:

- `com.goodcover:scala-reflect:2.13.18-goodcover.1-SNAPSHOT`

Consumers must exclude `org.scala-lang:scala-reflect` so only one copy is on the classpath. Spark container images must replace Spark's bundled `scala-reflect-2.13.*.jar` (and `scala-library-2.13.*.jar` with `scala-library-3.9.0.jar`).

Pushes to `master` automatically build, test, verify checksums, and publish via GitHub Actions using repository secrets (`REPOSITORY_URL_SNAPSHOT`, `REPOSITORY_USERNAME`, `REPOSITORY_PASSWORD`). Pull requests run the same build and tests without access to publishing secrets.

To build, test, and stage a verified publication payload locally:

```sh
REVISION=$(git rev-parse HEAD) EVENT_TYPE=pull_request TARGET_BRANCH=master \
  ./scripts/prepare-publish.sh /tmp/scala-reflect-artifacts
```

To publish manually (supplying `REPOSITORY_URL_SNAPSHOT`, `REPOSITORY_USERNAME`, and `REPOSITORY_PASSWORD` via environment):

```sh
REVISION=$(git rev-parse HEAD) EVENT_TYPE=push TARGET_BRANCH=master \
  python3 scripts/publish.py /tmp/scala-reflect-artifacts --publish
```
