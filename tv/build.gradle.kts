// The versions go together: Android Gradle plugin 8.13 wants Gradle 8.13 or later and JDK 17; Kotlin 2.3.21 is tested with
// Gradle up to 9.3 and with that plugin. Gradle itself (8.14.5) is pinned in .github/workflows/ci.yml.
plugins {
    id("com.android.application") version "8.13.2" apply false
    id("org.jetbrains.kotlin.android") version "2.3.21" apply false
}
