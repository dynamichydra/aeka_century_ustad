# Keep Google Play Services Auth / SMS User Consent API classes & Parcelables under R8
-keep class com.google.android.gms.auth.api.phone.** { *; }
-keep class com.google.android.gms.common.api.** { *; }
-keep class com.google.android.gms.common.api.Status { *; }
-keepclassmembers class * implements android.os.Parcelable {
    public static final ** CREATOR;
}
