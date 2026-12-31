# يعدّل مشروع أندرويد المولَّد: المعرّف والاسم والأيقونة والإنترنت ورابط الرجوع من Google والتوقيع
import pathlib, re, shutil
root = pathlib.Path('android/app')
m = root / 'src/main/AndroidManifest.xml'
s = m.read_text()
s = s.replace('android:label="qfy"', 'android:label="Take time"')
s = s.replace('<application', ''.join(f'<uses-permission android:name="android.permission.{p}"/>\n    ' for p in ['INTERNET', 'RECORD_AUDIO', 'CAMERA', 'MODIFY_AUDIO_SETTINGS', 'ACCESS_NETWORK_STATE', 'POST_NOTIFICATIONS']) + '<uses-feature android:name="android.hardware.camera" android:required="false"/>\n    <application', 1)
s = s.replace('</activity>', '''    <meta-data android:name="flutter_deeplinking_enabled" android:value="false"/>
            <intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="app.qfy.social" android:host="login"/>
            </intent-filter>
        </activity>''', 1)
s = s.replace('</application>', '    <meta-data android:name="com.google.firebase.messaging.default_notification_channel_id" android:value="qfy"/>\n    </application>', 1)
m.write_text(s)

# إعداد Firebase (قيم عامة موجودة داخل أي تطبيق) بدل ملف google-services.json
firebase = {'google_app_id': '1:568795865649:android:91ed8b9d00c8b6e9b0eb10', 'gcm_defaultSenderId': '568795865649',
            'google_api_key': 'AIzaSyAhcjyx70F_FuPjI8d5zITBCVYhj4zKHaA', 'project_id': 'qfy-app-6446a',
            'google_storage_bucket': 'qfy-app-6446a.firebasestorage.app'}
(root / 'src/main/res/values/firebase.xml').write_text('<resources>\n' + ''.join(f'    <string name="{k}" translatable="false">{v}</string>\n' for k, v in firebase.items()) + '</resources>\n')
for d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']:
    shutil.copy(f'icons/{d}.png', root / f'src/main/res/mipmap-{d}/ic_launcher.png')
# أيقونة متكيفة: يقصها كل هاتف بشكله دون أن يضيع الشعار
res = root / 'src/main/res'
shutil.copy('icons/foreground.png', res / 'mipmap-xxxhdpi/ic_launcher_fg.png')
(res / 'mipmap-anydpi-v26').mkdir(exist_ok=True)
(res / 'mipmap-anydpi-v26/ic_launcher.xml').write_text('<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n    <background android:drawable="@color/ic_bg"/>\n    <foreground android:drawable="@mipmap/ic_launcher_fg"/>\n</adaptive-icon>\n')
(res / 'values/ic_bg.xml').write_text('<resources>\n    <color name="ic_bg">' + pathlib.Path('icons/color.txt').read_text().strip() + '</color>\n</resources>\n')
g = root / 'build.gradle.kts'
s = g.read_text()
s = re.sub(r'applicationId = "[^"]+"', 'applicationId = "app.qfy.social"', s)
assert 'applicationId = "app.qfy.social"' in s
s = s.replace('    buildTypes {', '''    signingConfigs {
        create("own") {
            System.getenv("KEYSTORE_FILE")?.let {
                storeFile = file(it)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = "qfy"
                keyPassword = System.getenv("KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {''', 1)
s = s.replace('signingConfig = signingConfigs.getByName("debug")',
              'signingConfig = signingConfigs.getByName(if (System.getenv("KEYSTORE_FILE") != null) "own" else "debug")')
assert '"own" else "debug"' in s
g.write_text(s)

# أداة lint الخاصة بأندرويد تنهار أحياناً داخل الإضافات؛ لا نحتاجها لإنتاج الملف
with open('android/build.gradle.kts', 'a') as f:
    f.write('\ngradle.taskGraph.whenReady { allTasks.filter { it.name.startsWith("lintVital") }.forEach { it.enabled = false } }\n')

# lint يحتاج Java 21: نثبّت إصدار Java الذي تعمل عليه Gradle
import os
pathlib.Path('android/gradle/gradle-daemon-jvm.properties').unlink(missing_ok=True)
if os.environ.get('JAVA_HOME'):
    with open('android/gradle.properties', 'a') as f:
        f.write(f"\norg.gradle.java.home={os.environ['JAVA_HOME']}\n")

# صورة مصغّرة للفيديو من أندرويد مباشرة دون إضافة خارجية
main = next(pathlib.Path('android/app/src/main/kotlin').rglob('MainActivity.kt'))
package = main.read_text().splitlines()[0]
main.write_text(package + '''

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import java.nio.ByteBuffer
import android.media.MediaRecorder
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val pool = Executors.newFixedThreadPool(2)
    private var recorder: MediaRecorder? = null
    private var recording: File? = null

    private fun stopRecording(): String? {
        val current = recorder ?: return null
        recorder = null
        return try {
            current.stop()
            recording?.path
        } catch (e: Exception) {
            null
        } finally {
            current.release()
        }
    }

    private fun trim(input: String, start: Long, end: Long): String {
        val out = File.createTempFile("cut", ".mp4", cacheDir)
        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        try {
            extractor.setDataSource(input)
            val writer = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = writer
            val tracks = HashMap<Int, Int>()
            var size = 4 * 1024 * 1024
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/") || mime.startsWith("audio/")) {
                    extractor.selectTrack(i)
                    tracks[i] = writer.addTrack(format)
                    if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) size = maxOf(size, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE))
                }
            }
            val meta = MediaMetadataRetriever()
            meta.setDataSource(input)
            meta.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull()?.let { writer.setOrientationHint(it) }
            meta.release()
            extractor.seekTo(start * 1000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val base = extractor.sampleTime
            writer.start()
            val buffer = ByteBuffer.allocate(size)
            val info = MediaCodec.BufferInfo()
            while (true) {
                val read = extractor.readSampleData(buffer, 0)
                val time = extractor.sampleTime
                if (read < 0 || time > end * 1000) break
                val track = tracks[extractor.sampleTrackIndex]
                if (track != null && time >= base) {
                    val key = if (extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                    info.set(0, read, time - base, key)
                    writer.writeSampleData(track, buffer, info)
                }
                extractor.advance()
            }
            writer.stop()
            return out.path
        } finally {
            muxer?.release()
            extractor.release()
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qfy/notify").setMethodCallHandler { call, result ->
            val manager = getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) {
                manager.createNotificationChannel(NotificationChannel("qfy", "Take time", NotificationManager.IMPORTANCE_HIGH))
            }
            if (call.method == "device") {
                result.success(Build.MANUFACTURER + " " + Build.MODEL)
                return@setMethodCallHandler
            }
            if (call.method == "ask") {
                if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
                    requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 8)
                }
            } else {
                val builder = if (Build.VERSION.SDK_INT >= 26) {
                    Notification.Builder(this, "qfy")
                } else {
                    Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL)
                }
                val open = packageManager.getLaunchIntentForPackage(packageName)!!.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                builder.setSmallIcon(android.R.drawable.ic_dialog_email)
                    .setContentTitle(call.argument<String>("title"))
                    .setContentText(call.argument<String>("body"))
                    .setAutoCancel(true)
                    .setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
                manager.notify(call.argument<String>("tag"), 0, builder.build())
            }
            result.success(null)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qfy/jpeg").setMethodCallHandler { call, result ->
            val path = call.argument<String>("path")!!
            val quality = call.argument<Int>("quality") ?: 92
            pool.execute {
                var out: String? = null
                try {
                    val bitmap = BitmapFactory.decodeFile(path)
                    val file = File.createTempFile("photo", ".jpg", cacheDir)
                    file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, quality, it) }
                    bitmap.recycle()
                    out = file.path
                } catch (e: Exception) {
                }
                runOnUiThread { result.success(out) }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qfy/recorder").setMethodCallHandler { call, result ->
            if (call.method == "stop") {
                result.success(stopRecording())
            } else if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 7)
                result.success(false)
            } else {
                stopRecording()
                try {
                    val file = File.createTempFile("voice", ".m4a", cacheDir)
                    val next = MediaRecorder()
                    next.setAudioSource(MediaRecorder.AudioSource.MIC)
                    next.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                    next.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                    next.setAudioEncodingBitRate(64000)
                    next.setAudioSamplingRate(44100)
                    next.setMaxDuration(180000)
                    next.setOutputFile(file.path)
                    next.prepare()
                    next.start()
                    recorder = next
                    recording = file
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qfy/video").setMethodCallHandler { call, result ->
            val path = call.argument<String>("path")!!
            val start = call.argument<Number>("start")!!.toLong()
            val end = call.argument<Number>("end")!!.toLong()
            pool.execute {
                var out: String? = null
                try {
                    out = trim(path, start, end)
                } catch (e: Exception) {
                }
                runOnUiThread { result.success(out) }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qfy/thumb").setMethodCallHandler { call, result ->
            val url = call.arguments as String
            pool.execute {
                var bytes: ByteArray? = null
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(url, HashMap<String, String>())
                    retriever.getFrameAtTime(0)?.let { frame ->
                        val width = 360
                        val height = frame.height * width / frame.width
                        val out = ByteArrayOutputStream()
                        Bitmap.createScaledBitmap(frame, width, height, true).compress(Bitmap.CompressFormat.JPEG, 75, out)
                        bytes = out.toByteArray()
                    }
                } catch (e: Exception) {
                } finally {
                    retriever.release()
                }
                runOnUiThread { result.success(bytes) }
            }
        }
    }
}
''')

pathlib.Path('android/app/proguard-rules.pro').write_text('-keep class org.webrtc.** { *; }\n-keep class com.cloudwebrtc.** { *; }\n')
