package com.goodcover.scalareflect;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.lang.annotation.Annotation;
import java.lang.reflect.Method;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.Enumeration;
import java.util.jar.JarEntry;
import java.util.jar.JarFile;

/**
 * Extracts decoded Scala 2.13 {@code @ScalaSignature} and {@code @ScalaLongSignature} pickle bytes
 * from {@code scala-library} into {@code META-INF/scala213-sigs/<binaryName>.sig} so patched
 * {@code scala-reflect} can unpickle standard library symbols when running on Scala 3.8+/3.9's
 * pickle-free {@code scala-library}.
 */
public final class ExtractSigs {

  private ExtractSigs() {}

  @SuppressWarnings("unchecked")
  public static void main(String[] args) throws Exception {
    if (args.length != 3) {
      System.err.println("Usage: ExtractSigs <scala-library-2.13.jar> <scala-reflect-2.13.jar> <output-dir>");
      System.exit(2);
    }

    File libJar = new File(args[0]);
    File reflectJar = new File(args[1]);
    Path outDir = Paths.get(args[2]);
    Files.createDirectories(outDir);

    URL[] urls = new URL[] { libJar.toURI().toURL(), reflectJar.toURI().toURL() };
    try (URLClassLoader cl = new URLClassLoader(urls, null);
         JarFile jf = new JarFile(libJar)) {
      Class<? extends Annotation> sigCls =
          (Class<? extends Annotation>) cl.loadClass("scala.reflect.ScalaSignature");
      Class<? extends Annotation> longSigCls =
          (Class<? extends Annotation>) cl.loadClass("scala.reflect.ScalaLongSignature");
      Method sigBytes = sigCls.getMethod("bytes");
      Method longSigBytes = longSigCls.getMethod("bytes");
      Class<?> byteCodecs = cl.loadClass("scala.reflect.internal.pickling.ByteCodecs");
      Method decode = byteCodecs.getMethod("decode", byte[].class);

      int count = 0;
      long totalBytes = 0;
      Enumeration<JarEntry> entries = jf.entries();
      while (entries.hasMoreElements()) {
        JarEntry entry = entries.nextElement();
        String name = entry.getName();
        if (!name.endsWith(".class")) {
          continue;
        }
        String clsName = name.substring(0, name.length() - 6).replace('/', '.');
        try {
          Class<?> c = Class.forName(clsName, false, cl);
          byte[] raw = null;
          Annotation sig = c.getAnnotation(sigCls);
          if (sig != null) {
            raw = ((String) sigBytes.invoke(sig)).getBytes(StandardCharsets.UTF_8);
          } else {
            Annotation longSig = c.getAnnotation(longSigCls);
            if (longSig != null) {
              String[] parts = (String[]) longSigBytes.invoke(longSig);
              ByteArrayOutputStream baos = new ByteArrayOutputStream();
              for (String part : parts) {
                baos.write(part.getBytes(StandardCharsets.UTF_8));
              }
              raw = baos.toByteArray();
            }
          }
          if (raw != null) {
            int len = (Integer) decode.invoke(null, (Object) raw);
            byte[] decoded = Arrays.copyOf(raw, len);
            Files.write(outDir.resolve(clsName + ".sig"), decoded);
            count++;
            totalBytes += decoded.length;
          }
        } catch (Throwable ignored) {
          // Skip classes that cannot be loaded standalone (e.g. optional JDK/platform hooks).
        }
      }
      if (count < 700) {
        throw new IllegalStateException("Expected >= 700 Scala 2.13 signatures, extracted only " + count);
      }
      System.out.println("Extracted " + count + " Scala 2.13 signatures (" + totalBytes + " bytes)");
    }
  }
}
