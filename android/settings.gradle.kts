pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
        maven("https://jitpack.io") {
            content {
                includeGroup("com.walletconnect.Scarlet")
                includeGroup("com.github.komputing")
                includeGroup("com.github.komputing.khash")
                includeGroup("com.github.komputing.khex")
                includeGroup("com.github.komputing.kethereum")
                includeGroup("com.github.multiformats")
            }
        }
    }
}
rootProject.name = "Swapper"
include(":app")
