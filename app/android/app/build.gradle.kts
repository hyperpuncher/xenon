plugins {
	id("com.android.application")
}

val sdlJavaDir = providers.gradleProperty("sdlJavaDir").orNull
val jniLibsDir = providers.gradleProperty("jniLibsDir").orNull
val assetsDir = providers.gradleProperty("assetsDir").orNull
val outBuildDir = providers.gradleProperty("xenonBuildDir").orNull
val appVersionName = providers.gradleProperty("appVersionName").orElse("0.1.0").get()
val appVersionCode = providers.gradleProperty("appVersionCode").map(String::toInt).orElse(1).get()
fun opt(name: String): String? =
	System.getenv(name)?.takeIf { it.isNotEmpty() } ?: providers.gradleProperty(name).orNull?.takeIf { it.isNotEmpty() }

val releaseKeystorePath = opt("ANDROID_KEYSTORE_PATH")
val hasReleaseSigning = releaseKeystorePath != null

if (outBuildDir != null) {
	layout.buildDirectory.set(file(outBuildDir))
}

android {
	namespace = "org.hyperpuncher.xenon"
	compileSdk = 37
	buildToolsVersion = "37.0.0"

	defaultConfig {
		applicationId = "org.hyperpuncher.xenon"
		minSdk = 29
		targetSdk = 37
		versionCode = appVersionCode
		versionName = appVersionName

		ndk {
			abiFilters += listOf("arm64-v8a", "armeabi-v7a")
		}
	}

	signingConfigs {
		create("release") {
			enableV1Signing = false
			enableV2Signing = true
			enableV3Signing = true
			if (hasReleaseSigning) {
				storeFile = file(releaseKeystorePath!!)
				storePassword = opt("ANDROID_KEYSTORE_PASSWORD")
				keyAlias = opt("ANDROID_KEY_ALIAS")
				keyPassword = opt("ANDROID_KEY_PASSWORD")
			}
		}
	}

	buildTypes {
		release {
			isMinifyEnabled = true
			isShrinkResources = true
			signingConfig = signingConfigs.getByName(if (hasReleaseSigning) "release" else "debug")
			proguardFiles(
				getDefaultProguardFile("proguard-android-optimize.txt"),
				"proguard-rules.pro"
			)
		}
	}

	compileOptions {
		sourceCompatibility = JavaVersion.VERSION_17
		targetCompatibility = JavaVersion.VERSION_17
	}

	sourceSets {
		getByName("main") {
			if (sdlJavaDir != null) {
				java.srcDir(sdlJavaDir)
			}
			if (jniLibsDir != null) {
				jniLibs.srcDir(jniLibsDir)
			}
			if (assetsDir != null) {
				assets.srcDir(assetsDir)
			}
		}
	}
}

dependencies {
	implementation("androidx.annotation:annotation:1.9.1")
	implementation("androidx.media3:media3-exoplayer:1.11.1")
	implementation("androidx.media3:media3-ui:1.11.1")
	implementation("androidx.media3:media3-datasource:1.11.1")
	implementation("androidx.media3:media3-extractor:1.11.1")
}
