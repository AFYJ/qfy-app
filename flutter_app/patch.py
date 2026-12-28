# يعدّل مشروع أندرويد المولَّد: المعرّف والاسم والأيقونة والإنترنت ورابط الرجوع من Google والتوقيع
import pathlib, re, shutil
root = pathlib.Path('android/app')
m = root / 'src/main/AndroidManifest.xml'
s = m.read_text()
s = s.replace('android:label="qfy"', 'android:label="QFY"')
s = s.replace('<application', '<uses-permission android:name="android.permission.INTERNET"/>\n    <application', 1)
s = s.replace('</activity>', '''    <meta-data android:name="flutter_deeplinking_enabled" android:value="false"/>
            <intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="app.qfy.social" android:host="login"/>
            </intent-filter>
        </activity>''', 1)
m.write_text(s)
for d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']:
    shutil.copy(f'icons/{d}.png', root / f'src/main/res/mipmap-{d}/ic_launcher.png')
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

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val pool = Executors.newFixedThreadPool(2)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
