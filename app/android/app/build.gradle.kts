plugins {
	id("com.android.application")
}

val sdlJavaDir = providers.gradleProperty("sdlJavaDir").orNull
val jniLibsDir = providers.gradleProperty("jniLibsDir").orNull
val assetsDir = providers.gradleProperty("assetsDir").orNull
val outBuildDir = providers.gradleProperty("xenonBuildDir").orNull
if (outBuildDir != null) {
	layout.buildDirectory.set(file(outBuildDir))
}

android {
	namespace = "org.hyperpuncher.xenon"
	compileSdk = 36

	defaultConfig {
		applicationId = "org.hyperpuncher.xenon"
		minSdk = 29
		targetSdk = 36
		versionCode = 1
		versionName = "0.1.0"

		ndk {
			abiFilters += listOf("arm64-v8a", "armeabi-v7a")
		}
	}

	signingConfigs {
		create("release") {
			val ks = System.getenv("ANDROID_KEYSTORE")
			if (!ks.isNullOrEmpty()) {
				storeFile = file(ks)
				storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
				keyAlias = System.getenv("ANDROID_KEY_ALIAS")
				keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
			}
		}
	}

	buildTypes {
		release {
			isMinifyEnabled = true
			isShrinkResources = true
			signingConfig = if (!System.getenv("ANDROID_KEYSTORE").isNullOrEmpty()) {
				signingConfigs.getByName("release")
			} else {
				signingConfigs.getByName("debug")
			}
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
