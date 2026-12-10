import re, sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
s = re.sub(r'android:label="[^"]*"', 'android:label="G Game Pro"', s, count=1)
svc = '''<service
            android:name="com.abdou.keymapper.KeyService"
            android:exported="true"
            android:label="@string/km_name"
            android:permission="android.permission.BIND_ACCESSIBILITY_SERVICE">
            <intent-filter>
                <action android:name="android.accessibilityservice.AccessibilityService"/>
            </intent-filter>
            <meta-data
                android:name="android.accessibilityservice"
                android:resource="@xml/accessibility_config"/>
        </service>
    </application>'''
s = s.replace('</application>', svc, 1)
open(p, 'w', encoding='utf-8').write(s)
