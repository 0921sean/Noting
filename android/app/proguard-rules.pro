# flutter_local_notifications uses Gson TypeToken generics; R8 full mode strips them
# -> "Missing type parameter" crash (ScheduledNotificationBootReceiver, schedule calls). 2026-12-14
-keepattributes Signature
-keepattributes *Annotation*
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keep public class * implements java.lang.reflect.Type
-keep class com.dexterous.** { *; }
