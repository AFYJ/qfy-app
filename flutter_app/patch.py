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
