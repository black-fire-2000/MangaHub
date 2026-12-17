# Delta update JNI bridge: class/method names are bound from native code
# (Java_com_github_sisong_ApkPatch_patch) and must never be renamed/stripped.
-keep class com.github.sisong.ApkPatch { *; }
-keep class com.ahmed.mangahub.delta.** { *; }
