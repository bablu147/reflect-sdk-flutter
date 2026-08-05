allprojects {
    repositories {
        google()
        mavenCentral()
        // Required: the shared native core is published on JitPack as
        // com.github.bablu147:reflect-android. A PLUGIN cannot inject this for you —
        // this root `allprojects` block wins over anything the plugin declares, so the
        // core resolves ONLY if the app adds it here. Without it the build fails with
        // "Could not find com.github.bablu147:reflect-android:<version>" having
        // searched google/mavenCentral/download.flutter.io and nothing else.
        maven { url = uri("https://jitpack.io") }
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

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
