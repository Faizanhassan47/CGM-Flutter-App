import java.io.File

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

// Flutter's copyJniLibs* tasks declare intermediateDir as @InputDirectory.
// On a clean Windows build that folder does not exist yet, so Gradle fails
// configuration validation before compileFlutterBuild can create it.
gradle.taskGraph.whenReady {
    listOf("debug", "profile", "release").forEach { variant ->
        File(newBuildDir.asFile, "app/intermediates/flutter/$variant").mkdirs()
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
