import scala.reflect.runtime.{ universe as ru }
import org.apache.spark.sql.delta.actions.Action

/**
 * Verifies scala-reflect runtime reflection from Scala 3.9 bytecode on a pure Scala 3.9
 * standard library classpath (no Scala 2.13 scala-library present), exercising both core
 * stdlib symbols (scala/scala3#25896) and Delta Lake 4.5.0 / Spark 4.3.0 ExpressionEncoder reflection.
 */
object Scala39CompatTest {

  private def check(condition: Boolean, message: => String): Unit =
    if (!condition) throw new AssertionError(s"Check failed: $message")

  def main(args: Array[String]): Unit = {
    // 1. Confirm we are running against Scala 3.9 stdlib (Array.tasty exists, no @ScalaSignature).
    check(
      classOf[Array[AnyRef]].getComponentType != null,
      "JVM array sanity check"
    )
    val scalaArrayCls = Class.forName("scala.Array")
    check(
      scalaArrayCls.getAnnotation(classOf[scala.reflect.ScalaSignature]) == null,
      "Expected pickle-free Scala 3.8+/3.9 scala.Array on classpath"
    )
    check(
      scalaArrayCls.getResource("/scala/Array.tasty") != null,
      "Expected Scala 3 TASTy file /scala/Array.tasty on classpath"
    )

    // 2. Initialize JavaUniverse and verify core stdlib reflection (scala/scala3#25896).
    val mirror   = ru.runtimeMirror(getClass.getClassLoader)
    val arraySym = mirror.staticClass("scala.Array")
    val arrayMod = mirror.staticModule("scala.Array")
    check(arraySym.isClass, "scala.Array should resolve as class")
    check(
      arrayMod.typeSignature.member(ru.TermName("apply")) != ru.NoSymbol,
      "scala.Array companion should expose apply members"
    )

    // 3. Verify package object scala aliases (Serializable, Seq, Map) and symbolic classes (::).
    val scalaPkg = mirror.staticModule("scala.package")
    check(
      scalaPkg.typeSignature.member(ru.TypeName("Serializable")) != ru.NoSymbol,
      "scala.package should expose Serializable type alias"
    )
    check(
      scalaPkg.typeSignature.member(ru.TypeName("Seq")) != ru.NoSymbol,
      "scala.package should expose Seq type alias"
    )
    check(
      mirror.staticClass("scala.collection.immutable.$colon$colon").isClass,
      "scala.collection.immutable.:: should resolve"
    )

    val listTpe = mirror.staticClass("scala.collection.immutable.List").toType
    val seqSym  = mirror.staticClass("scala.collection.immutable.Seq")
    check(listTpe.baseClasses.contains(seqSym), "List should have Seq as base class")

    // 4. Exercise Delta Lake 4.5.0 runtime reflection (Action.logSchema uses ExpressionEncoder[SingleAction]).
    val logSchema = Action.logSchema
    check(logSchema != null && logSchema.fieldNames.length >= 6, "Delta Action.logSchema should have expected fields")
    for (field <- Seq("add", "remove", "metaData", "protocol", "commitInfo")) {
      check(logSchema(field) != null, s"Delta logSchema should contain '$field'")
    }
    val addFileSchema = Action.addFileSchema
    check(addFileSchema != null && addFileSchema("path") != null, "Delta addFileSchema should contain 'path'")

    println(
      s"PASS: Scala 3.9 stdlib + Delta 4.5.0 Action.logSchema (${logSchema.fieldNames.length} top-level fields) verified cleanly."
    )
  }
}
