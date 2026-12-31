# Flutter Wrapper
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn com.google.android.play.core.**

# Keep app entry points, foreground service, and home screen widget
-keep class com.github.pacalini.pica_comic.** { *; }

# AGP 9 / R8 full mode: Room & WorkManager consumer rules in room-runtime:2.5.0
# and work-runtime:2.9.0 omit <init>(), causing runtime crashes on startup
# ("Failed to create an instance of class androidx.work.impl.WorkDatabase").
-keep class * extends androidx.room.RoomDatabase {
    <init>();
}
-keep class androidx.work.impl.WorkDatabase_Impl { *; }
-keep class * extends androidx.room.migration.AutoMigrationSpec {
    <init>();
}
-keep class * extends androidx.work.Worker {
    public <init>(...);
}
-keep class * extends androidx.work.ListenableWorker {
    public <init>(...);
}
-keep class * extends androidx.work.InputMerger {
    public <init>(...);
}
-keep class androidx.work.WorkerParameters { *; }
-keep public class * extends androidx.glance.appwidget.action.ActionCallback {
    <init>();
}

# ONNX Runtime (required by flutter_onnxruntime for JNI lookups)
-keep class ai.onnxruntime.** { *; }

# sqlite3_flutter_libs native loader
-keep class eu.simonbinder.sqlite3_flutter_libs.** { *; }

# flutter_local_notifications + Gson serialization
-keep class com.dexterous.** { *; }
-keepattributes Signature
-keepattributes *Annotation*
-dontwarn sun.misc.**
-keep class * extends com.google.gson.TypeAdapter
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer
-keepclassmembers,allowobfuscation class * {
    @com.google.gson.annotations.SerializedName <fields>;
}
-keep,allowobfuscation,allowshrinking class com.google.gson.reflect.TypeToken
-keep,allowobfuscation,allowshrinking class * extends com.google.gson.reflect.TypeToken

# Workaround for androidx.versionedparcelable / ParcelImpl under R8 full mode
-keep class * implements androidx.versionedparcelable.VersionedParcelable {
    <init>();
}
-keep public class androidx.versionedparcelable.ParcelImpl {
    <init>(...);
}
