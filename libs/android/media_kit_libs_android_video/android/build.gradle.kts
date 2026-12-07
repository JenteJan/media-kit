import java.io.File
import java.net.URI
import java.security.MessageDigest

group = "com.alexmercerind.media_kit_libs_android_video"
version = "1.0"

buildscript {
    val kotlinVersion = "2.4.20"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.3.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

android {
    namespace = "com.alexmercerind.media_kit_libs_android_video"
    compileSdk = flutter.compileSdkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
    }

    defaultConfig {
        minSdk = 24
    }
}

dependencies {
    implementation(fileTree(layout.buildDirectory.dir("output")) { include("*.jar") })
}

fun File.md5(): String {
    val digest = MessageDigest.getInstance("MD5")
    inputStream().use { input ->
        val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            digest.update(buffer, 0, count)
        }
    }
    return digest.digest().joinToString("") { byte -> "%02x".format(byte.toInt() and 0xff) }
}

val downloadDependencies by tasks.registering {
    doLast {
        val outputDirectory = layout.buildDirectory.dir("output").get().asFile
        project.delete(outputDirectory)
        outputDirectory.mkdirs()

        // A libmpv built here, to try a new build before it is released:
        // the jars in that folder, as they come out of libmpv-android-video-build,
        // in place of the downloads.
        val localJars = System.getenv("CHUDDER_LIBMPV_JARS")?.let(::File)
        if (localJars != null) {
            val jars = localJars.listFiles { file -> file.name.endsWith(".jar") }.orEmpty()
            if (jars.isEmpty()) throw GradleException("No jars in CHUDDER_LIBMPV_JARS=$localJars")
            jars.forEach { jar ->
                println("libmpv from $jar")
                project.copy {
                    from(jar)
                    into(outputDirectory)
                }
            }
            return@doLast
        }

        val filesToDownload = listOf(
            // libmpv 0.42 with FFmpeg 9.1 and the spdif muxer that audio
            // passthrough needs, built for Chudder (the stock build has no
            // spdif muxer, and passthrough hung every film). r2 sizes a
            // decoder's padded buffer as the picture it holds: with
            // hwdec=mediacodec the padding was stretched into view as green
            // bars. Build 2 adds two mpv options, both off by default:
            // --demuxer-cache-unselected-audio (switching audio tracks
            // continues from the cache) and --vo-mediacodec-embed-timed
            // (frames released on the display's vsync grid, so 24 fps keeps
            // its 3:2 cadence on a 60 Hz screen).
            Triple(
                "https://github.com/JenteJan/media-kit/releases/download/libmpv-android-0.42.0-chudder.2/full-arm64-v8a.jar",
                "32dfd74bbd07dcd021525220f0c5e2ba",
                layout.buildDirectory.file("libmpv-android-0.42.0-chudder.2/full-arm64-v8a.jar").get().asFile,
            ),
            Triple(
                "https://github.com/JenteJan/media-kit/releases/download/libmpv-android-0.42.0-chudder.2/full-armeabi-v7a.jar",
                "d37491de4380c261c8fb30eafde1a4f0",
                layout.buildDirectory.file("libmpv-android-0.42.0-chudder.2/full-armeabi-v7a.jar").get().asFile,
            ),
            Triple(
                "https://github.com/media-kit/libmpv-android-video-build/releases/download/v1.1.11/full-x86_64.jar",
                "44b7efdbaf3626d6b24afaf5d497a369",
                layout.buildDirectory.file("v1.1.11/full-x86_64.jar").get().asFile,
            ),
            Triple(
                "https://github.com/media-kit/libmpv-android-video-build/releases/download/v1.1.11/full-x86.jar",
                "e69a9bbd7fb587deb33dd10fecc2fecc",
                layout.buildDirectory.file("v1.1.11/full-x86.jar").get().asFile,
            ),
        )

        filesToDownload.forEach { (url, expectedMd5, destination) ->
            if (destination.exists() && destination.md5() != expectedMd5) {
                destination.delete()
                println("MD5 mismatch. File deleted: $destination")
            }

            if (!destination.exists()) {
                destination.parentFile.mkdirs()
                println("Downloading file from: $url")
                URI.create(url).toURL().openStream().use { input ->
                    destination.outputStream().use(input::copyTo)
                }
                if (destination.md5() != expectedMd5) {
                    throw GradleException("MD5 verification failed for $destination")
                }
            }

            project.copy {
                from(destination)
                into(outputDirectory)
            }
        }
    }
}

tasks.named("preBuild").configure {
    dependsOn(downloadDependencies)
}
